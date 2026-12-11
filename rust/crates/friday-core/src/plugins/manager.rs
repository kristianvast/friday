use std::collections::{BTreeMap, BTreeSet};
use std::fmt;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use friday_updater::{AuthenticodeVerifier, ReleasePublicKey, SystemAuthenticodeVerifier};
use serde_json::Value;

use crate::home::FridayHome;
use crate::settings::Settings;

use super::app_install::{AppInstallContext, install_app_artifact};
use super::app_paths::{AppInstallRoots, installed_app_version_with, open_installed_app_with};
use super::app_process::is_friday_chat_running;
use super::app_stage::{
    apply_staged_friday_chat_with, stage_friday_chat_update, staged_chat_version,
};
use super::clock::{Clock, SystemClock};
use super::download::{build_plugin_http_client, download_verified, fetch_index};
use super::error::PluginError;
use super::index::{DEFAULT_INDEX_URL, FRIDAY_CHAT_ID, InstalledPlugin, Listing, TargetPlatform};
use super::lifecycle::{
    LoadedPlugin, ManagerState, commit_library_install, reload_plugins, unload_plugin,
};
use super::runtime;
use super::services::{HostServices, SpeakerFn};
use super::storage::{
    library_path, read_installed, remove_file_best_effort, write_installed_atomic,
};

pub struct PluginManager {
    home: FridayHome,
    settings: Arc<Settings>,
    services: Arc<dyn HostServices>,
    clock: Arc<dyn Clock>,
    http: reqwest::Client,
    target: TargetPlatform,
    release_key: Option<ReleasePublicKey>,
    authenticode: Arc<dyn AuthenticodeVerifier>,
    app_roots: AppInstallRoots,
    state: Mutex<ManagerState>,
}

impl fmt::Debug for PluginManager {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PluginManager")
            .field("home", &self.home)
            .field("target", &self.target)
            .finish_non_exhaustive()
    }
}

impl PluginManager {
    pub fn new(
        home: FridayHome,
        settings: Arc<Settings>,
        services: Arc<dyn HostServices>,
    ) -> Result<Self, PluginError> {
        Self::with_clock_and_target(
            home,
            settings,
            services,
            Arc::new(SystemClock::new()),
            TargetPlatform::current(),
        )
    }

    pub fn with_clock_and_target(
        home: FridayHome,
        settings: Arc<Settings>,
        services: Arc<dyn HostServices>,
        clock: Arc<dyn Clock>,
        target: TargetPlatform,
    ) -> Result<Self, PluginError> {
        let http = build_plugin_http_client()?;
        Ok(Self {
            home,
            settings,
            services,
            clock,
            http,
            target,
            release_key: ReleasePublicKey::embedded().ok(),
            authenticode: Arc::new(SystemAuthenticodeVerifier),
            app_roots: AppInstallRoots::from_env(),
            state: Mutex::new(ManagerState::default()),
        })
    }

    #[must_use]
    pub fn with_app_install_config(
        mut self,
        release_key: Option<ReleasePublicKey>,
        authenticode: Arc<dyn AuthenticodeVerifier>,
        app_roots: AppInstallRoots,
    ) -> Self {
        self.release_key = release_key;
        self.authenticode = authenticode;
        self.app_roots = app_roots;
        self
    }

    pub const fn target(&self) -> TargetPlatform {
        self.target
    }

    pub fn installed_app_version(&self, listing: &Listing) -> Option<String> {
        installed_app_version_with(listing, self.target, &self.app_roots)
    }

    pub fn open_app(&self, listing: &Listing) -> Result<(), PluginError> {
        open_installed_app_with(listing, self.target, &self.app_roots)
    }

    pub fn has_staged_friday_chat(&self) -> bool {
        staged_chat_version(&self.home).is_some()
    }

    pub fn is_friday_chat_running(&self) -> bool {
        is_friday_chat_running(self.target, &self.app_roots)
    }

    pub async fn stage_friday_chat_update(&self) -> Result<bool, PluginError> {
        let listing = self
            .store()
            .into_iter()
            .find(|item| item.id == FRIDAY_CHAT_ID && item.app.is_some());
        let Some(listing) = listing else {
            return Ok(false);
        };
        let ctx = AppInstallContext {
            http: &self.http,
            target: self.target,
            roots: &self.app_roots,
            release_key: self.release_key.as_ref(),
            authenticode: &self.authenticode,
        };
        stage_friday_chat_update(&self.home, &ctx, &listing).await
    }

    pub async fn apply_staged_friday_chat(&self) -> Result<bool, PluginError> {
        self.apply_staged_friday_chat_if(self.is_friday_chat_running())
            .await
    }

    pub async fn apply_staged_friday_chat_if(&self, is_running: bool) -> Result<bool, PluginError> {
        let ctx = AppInstallContext {
            http: &self.http,
            target: self.target,
            roots: &self.app_roots,
            release_key: self.release_key.as_ref(),
            authenticode: &self.authenticode,
        };
        apply_staged_friday_chat_with(&self.home, &ctx, is_running).await
    }

    pub fn start(&self) {
        let saved = read_installed(&self.home);
        let mut kept = Vec::with_capacity(saved.len());
        let mut pruned = false;
        for item in saved {
            if item.listing.id == FRIDAY_CHAT_ID && item.listing.app.is_some() {
                if let Ok(path) = library_path(&self.home, &item.listing.id, &item.listing.version)
                {
                    remove_file_best_effort(&path);
                }
                pruned = true;
            } else {
                kept.push(item);
            }
        }
        if pruned {
            let _saved = write_installed_atomic(&self.home, &kept);
        }
        self.lock_state().installed = kept;
        reload_plugins(&self.home, &self.services, &self.state);
    }

    pub fn index_url(&self) -> String {
        self.settings
            .raw_string("pluginIndexURL")
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| DEFAULT_INDEX_URL.to_owned())
    }

    pub fn installed(&self) -> Vec<InstalledPlugin> {
        self.lock_state().installed.clone()
    }

    pub fn problems(&self) -> BTreeMap<String, String> {
        self.lock_state().problems.clone()
    }

    pub fn store(&self) -> Vec<Listing> {
        self.lock_state().store.clone()
    }

    pub fn store_problem(&self) -> Option<String> {
        self.lock_state().store_problem.clone()
    }

    pub async fn refresh_store(&self) -> Result<(), PluginError> {
        let url = self.index_url();
        match fetch_index(&self.http, &url).await {
            Ok(index) => {
                let mut guard = self.lock_state();
                guard.store = index.extensions;
                guard.store_problem = None;
                Ok(())
            }
            Err(err) => {
                self.lock_state().store_problem = Some(format!("Could not load the store: {err}"));
                Err(err)
            }
        }
    }

    pub async fn install(&self, listing: &Listing) -> Result<(), PluginError> {
        let result = self.install_inner(listing).await;
        if let Err(ref err) = result {
            self.lock_state()
                .problems
                .insert(listing.id.clone(), err.to_string());
        }
        result
    }

    async fn install_inner(&self, listing: &Listing) -> Result<(), PluginError> {
        let download = if listing.app.is_some() {
            let ctx = AppInstallContext {
                http: &self.http,
                target: self.target,
                roots: &self.app_roots,
                release_key: self.release_key.as_ref(),
                authenticode: &self.authenticode,
            };
            install_app_artifact(&ctx, listing).await?;
            self.lock_state().problems.remove(&listing.id);
            if listing.id == FRIDAY_CHAT_ID {
                return Ok(());
            }
            match listing.resolve_plugin_download(self.target) {
                Ok(Some(plugin_dl)) => plugin_dl,
                Ok(None) | Err(PluginError::UnsupportedPlatform { .. }) => return Ok(()),
                Err(err) => return Err(err),
            }
        } else {
            listing.resolve_download(self.target)?
        };
        let bytes = download_verified(&self.http, &download.url, &download.sha256).await?;
        commit_library_install(&self.home, &self.services, &self.state, listing, &bytes)
    }

    pub fn set_enabled(&self, id: &str, enabled: bool) -> Result<(), PluginError> {
        let snapshot = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let Some(item) = guard.installed.iter_mut().find(|i| i.listing.id == id) else {
                return Ok(());
            };
            item.enabled = enabled;
            guard.installed.clone()
        };
        write_installed_atomic(&self.home, &snapshot)?;
        reload_plugins(&self.home, &self.services, &self.state);
        Ok(())
    }

    pub fn uninstall(&self, id: &str) -> Result<(), PluginError> {
        let (removed, snapshot) = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            let removed = guard
                .installed
                .iter()
                .find(|item| item.listing.id == id)
                .cloned();
            if removed.is_none() {
                return Ok(());
            }
            guard.installed.retain(|item| item.listing.id != id);
            (removed, guard.installed.clone())
        };
        write_installed_atomic(&self.home, &snapshot)?;
        reload_plugins(&self.home, &self.services, &self.state);
        if let Some(item) = removed
            && let Ok(path) = library_path(&self.home, &item.listing.id, &item.listing.version)
        {
            remove_file_best_effort(&path);
        }
        Ok(())
    }

    pub fn declarations(&self, live: bool) -> Vec<Value> {
        runtime::declarations(&self.loaded_snapshot(), live)
    }

    pub fn instruction_block(&self) -> String {
        runtime::instruction_block(&self.loaded_snapshot())
    }

    pub fn narrated(&self) -> BTreeSet<String> {
        runtime::narrated(&self.loaded_snapshot())
    }

    pub fn call_tool(
        &self,
        tool_name: &str,
        arguments: &Value,
        speaker: Option<SpeakerFn>,
    ) -> Option<Value> {
        runtime::call_tool(&self.loaded_snapshot(), tool_name, arguments, speaker)
    }

    pub fn turn(&self, runner: &str, arguments: &[String], folder: &str) -> Value {
        runtime::turn(&self.loaded_snapshot(), runner, arguments, folder)
    }

    pub fn stop(&self, reason: &str) {
        runtime::stop(&self.loaded_snapshot(), &self.services, reason);
    }

    pub fn notify_event(&self, name: &str, payload: &Value) {
        runtime::notify_event(&self.loaded_snapshot(), name, payload);
    }

    pub fn tick_due(&self) -> Vec<String> {
        let loaded = self.loaded_snapshot();
        runtime::tick_due(
            &loaded,
            || self.loaded_snapshot(),
            self.clock.as_ref(),
            &self.services,
        )
    }

    pub fn shutdown(&self) {
        let previous = std::mem::take(&mut self.lock_state().loaded);
        for plugin in previous {
            unload_plugin(&self.services, &plugin);
        }
    }

    fn loaded_snapshot(&self) -> Vec<Arc<LoadedPlugin>> {
        self.lock_state().loaded.clone()
    }

    fn lock_state(&self) -> MutexGuard<'_, ManagerState> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl Drop for PluginManager {
    fn drop(&mut self) {
        self.shutdown();
    }
}
