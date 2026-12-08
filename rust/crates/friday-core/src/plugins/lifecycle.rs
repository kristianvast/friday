use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError, RwLock};

use serde_json::{Value, json};

use crate::home::FridayHome;
use crate::log::Log;

use super::clock::TickTracker;
use super::error::PluginError;
use super::host::{PluginBinding, register_binding, unregister_binding};
use super::index::{InstalledPlugin, Listing};
use super::loader::LoadedLibrary;
use super::services::{HostServices, SpeakerFn};
use super::storage::{
    library_path, remove_file_best_effort, write_installed_atomic, write_library_atomic,
};
use super::validate::validate_describe;

pub(super) struct LoadedPlugin {
    pub id: String,
    pub name: String,
    pub version: String,
    pub lease: String,
    pub slot_id: Option<usize>,
    pub library: LoadedLibrary,
    pub tools: Vec<Value>,
    pub tool_names: BTreeSet<String>,
    pub instructions: String,
    pub tick: Mutex<Option<TickTracker>>,
    pub narrated: BTreeSet<String>,
    pub voice_only: BTreeSet<String>,
    pub uses: BTreeSet<String>,
    pub speaker: Arc<RwLock<Option<SpeakerFn>>>,
}

#[derive(Default)]
pub(super) struct ManagerState {
    pub installed: Vec<InstalledPlugin>,
    pub loaded: Vec<Arc<LoadedPlugin>>,
    pub problems: BTreeMap<String, String>,
    pub store: Vec<Listing>,
    pub store_problem: Option<String>,
}

pub(super) fn commit_library_install(
    home: &FridayHome,
    services: &Arc<dyn HostServices>,
    state: &Mutex<ManagerState>,
    listing: &Listing,
    bytes: &[u8],
) -> Result<(), PluginError> {
    let dest = library_path(home, &listing.id, &listing.version)?;
    let old_path =
        unload_id_if_version_differs(home, services, state, &listing.id, &listing.version);
    write_library_atomic(home, &dest, bytes)?;
    if let Some(old) = old_path {
        remove_file_best_effort(&old);
    }
    let snapshot = {
        let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.installed.retain(|item| item.listing.id != listing.id);
        guard.installed.push(InstalledPlugin {
            listing: listing.clone(),
            enabled: true,
        });
        guard.installed.clone()
    };
    write_installed_atomic(home, &snapshot)?;
    reload_plugins(home, services, state);
    Ok(())
}

pub(super) fn unload_id_if_version_differs(
    home: &FridayHome,
    services: &Arc<dyn HostServices>,
    state: &Mutex<ManagerState>,
    id: &str,
    new_version: &str,
) -> Option<PathBuf> {
    let (to_unload, old_path) = {
        let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        let old_installed = guard
            .installed
            .iter()
            .find(|item| item.listing.id == id && item.listing.version != new_version)
            .cloned();
        let mut removed_loaded = Vec::new();
        guard.loaded.retain(|p| {
            if p.id == id {
                removed_loaded.push(Arc::clone(p));
                false
            } else {
                true
            }
        });
        let path = old_installed
            .and_then(|item| library_path(home, &item.listing.id, &item.listing.version).ok());
        (removed_loaded, path)
    };
    for plugin in to_unload {
        unload_plugin(services, &plugin);
    }
    old_path
}

pub(super) fn reload_plugins(
    home: &FridayHome,
    services: &Arc<dyn HostServices>,
    state: &Mutex<ManagerState>,
) {
    let (previous, enabled) = {
        let guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        let enabled: Vec<InstalledPlugin> = guard
            .installed
            .iter()
            .filter(|item| item.enabled)
            .cloned()
            .collect();
        (guard.loaded.clone(), enabled)
    };
    for plugin in &previous {
        let kept = enabled
            .iter()
            .any(|item| item.listing.id == plugin.id && item.listing.version == plugin.version);
        if !kept {
            unload_plugin(services, plugin);
        }
    }
    let mut next_loaded = Vec::new();
    let mut problems = BTreeMap::new();
    let mut newly_loaded = Vec::new();
    for item in &enabled {
        if let Some(existing) = previous
            .iter()
            .find(|p| p.id == item.listing.id && p.version == item.listing.version)
        {
            next_loaded.push(Arc::clone(existing));
            continue;
        }
        match load_one(home, services, &item.listing) {
            Ok(plugin) => {
                let plugin = Arc::new(plugin);
                newly_loaded.push(Arc::clone(&plugin));
                next_loaded.push(plugin);
            }
            Err(err) => {
                problems.insert(item.listing.id.clone(), err.to_string());
            }
        }
    }
    {
        let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.loaded = next_loaded;
    }
    for plugin in newly_loaded {
        let reply = plugin.library.call(&json!({
            "op": "load",
            "lease": plugin.lease,
        }));
        if let Some(note) = reply.get("note").and_then(Value::as_str)
            && !note.is_empty()
        {
            services.deliver_note(note);
        }
        if let Some(error) = reply.get("error").and_then(Value::as_str)
            && (plugin.uses.contains("provider") || !error.eq_ignore_ascii_case("unknown op"))
        {
            problems.insert(plugin.id.clone(), error.to_owned());
        }
    }
    let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
    guard.problems = problems;
}

pub(super) fn unload_plugin(services: &Arc<dyn HostServices>, plugin: &LoadedPlugin) {
    if let Some(slot_id) = plugin.slot_id {
        unregister_binding(slot_id);
    }
    services.clear_provider_endpoint(&plugin.lease);
    services.clear_provider_status(&plugin.lease);
    let _reply = plugin.library.call(&json!({ "op": "unload" }));
}

fn load_one(
    home: &FridayHome,
    services: &Arc<dyn HostServices>,
    listing: &Listing,
) -> Result<LoadedPlugin, PluginError> {
    let path = library_path(home, &listing.id, &listing.version)?;
    let mut library = LoadedLibrary::open(&listing.name, &path)?;
    let described = library.call(&json!({ "op": "describe", "friday": 1 }));
    let validated = validate_describe(listing, &described)?;
    let lease = generate_lease();
    let speaker = Arc::new(RwLock::new(None));
    let slot_id = if validated.uses.is_empty() {
        None
    } else {
        let binding = Arc::new(PluginBinding {
            extension_id: listing.id.clone(),
            uses: validated.uses.clone(),
            lease: lease.clone(),
            services: Arc::clone(services),
            speaker: Arc::clone(&speaker),
        });
        let slot = register_binding(binding);
        if let Err(err) = library.register_host(&listing.name, slot) {
            unregister_binding(slot);
            return Err(err);
        }
        Some(slot)
    };
    let tick = validated
        .tick_interval
        .map(|dur| TickTracker::new(dur.as_secs_f64()));
    Ok(LoadedPlugin {
        id: listing.id.clone(),
        name: listing.name.clone(),
        version: listing.version.clone(),
        lease,
        slot_id,
        library,
        tools: validated.tools,
        tool_names: validated.tool_names,
        instructions: validated.instructions,
        tick: Mutex::new(tick),
        narrated: validated.narrated,
        voice_only: validated.voice_only,
        uses: validated.uses,
        speaker,
    })
}

fn generate_lease() -> String {
    let mut bytes = [0u8; 16];
    if let Err(err) = getrandom::fill(&mut bytes) {
        Log::write(&format!("plugins: getrandom failed for lease: {err}"));
    }
    let mut hex = String::with_capacity(32);
    for byte in bytes {
        let _written = write!(&mut hex, "{byte:02x}");
    }
    hex
}
