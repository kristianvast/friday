#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_account;
#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_agents;
pub(crate) mod commands_connections;
#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_core;
#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_friday;
#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_memory;
#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_store;
#[expect(
    clippy::needless_pass_by_value,
    reason = "tauri::command macro extracts State, AppHandle, and payloads by value"
)]
pub(crate) mod commands_system;
pub(crate) mod types;
pub(crate) mod types_system;

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, PoisonError};

use friday_core::account::{Account, BrowserOpener};
use friday_core::capture::{ActivityStore, CaptureSettings};
use friday_core::cloud_context::CloudContext;
use friday_core::connections::{ConnectedServices, ConnectionStatus, McpServer};
use friday_core::home::FridayHome;
use friday_core::log::Log;
use friday_core::memory::Memory;
use friday_core::plugins::{DefaultHostServices, PluginManager};
use friday_core::proactive::ProactiveService;
use friday_core::provider::Provider;
use friday_core::settings::Settings;
use friday_core::skills::SkillsStore;
use friday_updater::{CurrentBuild, VerifiedRelease};
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};

use crate::signin::TauriBrowserOpener;

pub(crate) const DASHBOARD_WINDOW_LABEL: &str = "dashboard";

#[derive(Debug, Clone, Default)]
pub(crate) struct PreviewConnections {
    pub(crate) servers: Vec<McpServer>,
    pub(crate) statuses: BTreeMap<String, ConnectionStatus>,
}

#[derive(Debug, Default)]
pub(crate) struct UpdaterRuntimeState {
    pub(crate) last_checked: Option<String>,
    pub(crate) status_message: String,
    pub(crate) error_message: Option<String>,
    pub(crate) available: Option<VerifiedRelease>,
    pub(crate) busy: bool,
    pub(crate) last_notified_key: Option<String>,
}

pub(crate) struct DashboardState {
    pub(crate) home: FridayHome,
    pub(crate) settings: Arc<Settings>,
    pub(crate) account: Arc<Account>,
    pub(crate) provider: Arc<Provider>,
    pub(crate) memory: Arc<Memory>,
    pub(crate) activity_store: Option<Arc<ActivityStore>>,
    pub(crate) proactive: Arc<ProactiveService>,
    pub(crate) connected: Arc<ConnectedServices>,
    pub(crate) skills: Mutex<SkillsStore>,
    pub(crate) plugins: Arc<PluginManager>,
    pub(crate) cloud: tokio::sync::Mutex<CloudContext>,
    pub(crate) updater: Mutex<UpdaterRuntimeState>,
    pub(crate) preview_connections: Mutex<Option<PreviewConnections>>,
}

impl std::fmt::Debug for DashboardState {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("DashboardState")
            .field("home", &self.home)
            .finish_non_exhaustive()
    }
}

impl DashboardState {
    pub(crate) fn new(
        home: FridayHome,
        settings: Arc<Settings>,
        account: Arc<Account>,
        browser: Option<Arc<dyn BrowserOpener>>,
    ) -> std::io::Result<Self> {
        let provider = Arc::new(
            Provider::from_home(&home, Some(Arc::clone(&account)))
                .map_err(std::io::Error::other)?,
        );
        let memory = Arc::new(Memory::new(home.path()));
        let activity_store = ActivityStore::open(&home).ok().map(Arc::new);
        let proactive = Arc::new(ProactiveService::open(home.clone()));
        let connected = Arc::new(ConnectedServices::new(
            home.clone(),
            Arc::clone(&settings),
            browser,
        ));
        let _reloaded = connected.store.reload();
        let skills = Mutex::new(SkillsStore::open(&home));
        let plugins = Arc::new(
            PluginManager::new(
                home.clone(),
                Arc::clone(&settings),
                Arc::new(DefaultHostServices),
            )
            .map_err(std::io::Error::other)?,
        );
        plugins.start();
        let cloud = tokio::sync::Mutex::new(CloudContext::new(
            &home,
            Arc::clone(&settings),
            Arc::clone(&account),
            Arc::clone(&memory),
        ));
        Ok(Self {
            home,
            settings,
            account,
            provider,
            memory,
            activity_store,
            proactive,
            connected,
            skills,
            plugins,
            cloud,
            updater: Mutex::new(UpdaterRuntimeState::default()),
            preview_connections: Mutex::new(None),
        })
    }

    pub(crate) fn set_preview_connections(&self, preview: Option<PreviewConnections>) {
        *self
            .preview_connections
            .lock()
            .unwrap_or_else(PoisonError::into_inner) = preview;
    }

    pub(crate) fn capture_settings(&self) -> CaptureSettings {
        CaptureSettings::load(&self.home)
    }

    pub(crate) fn current_build() -> Result<CurrentBuild, friday_updater::UpdaterError> {
        CurrentBuild::new(
            env!("CARGO_PKG_VERSION"),
            env!("FRIDAY_BUILD_NUMBER").parse().unwrap_or(0),
            "",
        )
    }

    /// Only builds from the release workflow take signed releases; a local build would replace itself with one.
    pub(crate) const fn release_channel() -> bool {
        matches!(env!("FRIDAY_BUILD_CHANNEL").as_bytes(), b"release")
    }
}

pub(crate) fn init(
    app: &AppHandle,
    home: &FridayHome,
    settings: &Arc<Settings>,
    account: &Arc<Account>,
) -> std::io::Result<()> {
    let browser: Arc<dyn BrowserOpener> = Arc::new(TauriBrowserOpener::new(app.clone()));
    let state = DashboardState::new(
        home.clone(),
        Arc::clone(settings),
        Arc::clone(account),
        Some(browser),
    )?;
    app.manage(Arc::new(state));
    Ok(())
}

pub(crate) fn open_dashboard_window(app: &AppHandle, page: Option<&str>) {
    if let Some(existing) = app.get_webview_window(DASHBOARD_WINDOW_LABEL) {
        if let Some(p) = page {
            let _emitted = existing.emit("dashboard-navigate", p);
        }
        let _u = existing.unminimize();
        let _s = existing.show();
        let _f = existing.set_focus();
        return;
    }
    let url = match page {
        Some(p) => format!("index.html?view=dashboard&page={p}"),
        None => "index.html?view=dashboard".to_owned(),
    };
    let builder =
        WebviewWindowBuilder::new(app, DASHBOARD_WINDOW_LABEL, WebviewUrl::App(url.into()))
            .title("Friday Dashboard")
            .inner_size(920.0, 700.0)
            .min_inner_size(760.0, 520.0)
            .resizable(true)
            .decorations(true)
            .focused(true);
    #[cfg(not(target_os = "macos"))]
    let builder = if let Some(dir) = crate::island::webview_data_dir() {
        builder.data_directory(dir)
    } else {
        builder
    };
    match builder.build() {
        Ok(win) => {
            crate::tray::set_window_icon(&win);
            let _f = win.set_focus();
        }
        Err(err) => Log::write(&format!("dashboard: failed to open window: {err}")),
    }
}

pub(crate) fn platform_label() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "Windows"
    }
    #[cfg(target_os = "linux")]
    {
        "Linux"
    }
    #[cfg(target_os = "macos")]
    {
        "macOS"
    }
}

pub(crate) fn talk_key_label() -> &'static str {
    #[cfg(target_os = "macos")]
    {
        "right ⌥"
    }
    #[cfg(not(target_os = "macos"))]
    {
        "right Ctrl"
    }
}
