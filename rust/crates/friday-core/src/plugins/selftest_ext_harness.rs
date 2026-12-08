use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};
use tokio::task::spawn_blocking;
use url::Url;

use crate::home::FridayHome;
use crate::settings::Settings;

use super::clock::{Clock, ManualClock};
use super::index::{TargetPlatform, sha256_hex};
use super::manager::PluginManager;
use super::services::{AccountCredentials, HandoffRequest, HostServices};

pub(super) struct BuiltExtension {
    pub id: String,
    pub listing: Value,
}

pub(super) const ALL_EXTENSION_IDS: &[&str] = &[
    "animations",
    "cloud-handoff",
    "daypad",
    "friday-agents",
    "local-models",
    "pokey",
    "text-friday",
];

pub(super) fn resolve_extensions_repo(settings: &Settings, args: &[String]) -> Option<PathBuf> {
    if let Some(dir) = settings.raw_string("extensionsRepo")
        && !dir.is_empty()
    {
        return Some(PathBuf::from(dir));
    }
    if let Ok(dir) = std::env::var("FRIDAY_EXTENSIONS_REPO")
        && !dir.is_empty()
    {
        return Some(PathBuf::from(dir));
    }
    if let Some(pos) = args.iter().position(|a| a == "--repo")
        && let Some(val) = args.get(pos + 1)
    {
        return Some(PathBuf::from(val));
    }
    let cwd = std::env::current_dir().ok()?;
    [
        cwd.join("../friday-extensions"),
        cwd.join("../../friday-extensions"),
        cwd.join("../m11-ext-ext"),
    ]
    .into_iter()
    .find(|candidate| candidate.join("extensions").is_dir())
}

pub(super) fn resolve_built_library(repo: &Path, settings: &Settings, id: &str) -> Option<PathBuf> {
    let stem = id.replace('-', "_");
    let filename = format!(
        "{}{stem}.{}",
        std::env::consts::DLL_PREFIX,
        std::env::consts::DLL_EXTENSION
    );
    let mut dirs = Vec::new();
    if let Some(dir) = settings.raw_string("extensionsDir")
        && !dir.is_empty()
    {
        dirs.push(PathBuf::from(dir));
    }
    if let Ok(dir) = std::env::var("FRIDAY_EXTENSIONS_DIR")
        && !dir.is_empty()
    {
        dirs.push(PathBuf::from(dir));
    }
    dirs.push(repo.join("target").join("release"));
    dirs.push(repo.join("target").join("debug"));
    dirs.into_iter()
        .map(|d| d.join(&filename))
        .find(|p| p.is_file())
}

pub(super) fn build_local_listing(
    repo: &Path,
    settings: &Settings,
    id: &str,
) -> Result<BuiltExtension, String> {
    let manifest_path = repo.join("extensions").join(id).join("extension.json");
    let raw = fs::read_to_string(&manifest_path)
        .map_err(|err| format!("missing manifest {}: {err}", manifest_path.display()))?;
    let mut listing: Value = serde_json::from_str(&raw)
        .map_err(|err| format!("invalid manifest {}: {err}", manifest_path.display()))?;
    let lib_path = resolve_built_library(repo, settings, id).ok_or_else(|| {
        format!(
            "built library for '{id}' not found under {}; run `cargo build --workspace` in friday-extensions",
            repo.display()
        )
    })?;
    let bytes = fs::read(&lib_path)
        .map_err(|err| format!("could not read {}: {err}", lib_path.display()))?;
    let abs = std::path::absolute(&lib_path).unwrap_or(lib_path);
    let url = Url::from_file_path(&abs)
        .map_err(|()| format!("invalid file URL for {}", abs.display()))?
        .to_string();
    let sha = sha256_hex(&bytes);
    let target = TargetPlatform::current().key();
    let obj = listing
        .as_object_mut()
        .ok_or_else(|| "manifest must be a JSON object".to_owned())?;
    obj.insert("url".to_owned(), json!(url));
    obj.insert("sha256".to_owned(), json!(sha));
    obj.insert(
        "downloads".to_owned(),
        json!({ target: { "url": url, "sha256": sha } }),
    );
    Ok(BuiltExtension {
        id: id.to_owned(),
        listing,
    })
}

pub(super) async fn install_local_extension(
    home: &FridayHome,
    services: Arc<dyn HostServices>,
    ext: &BuiltExtension,
) -> Result<Arc<PluginManager>, String> {
    let work = home.join(format!("ext-index-{}", ext.id));
    fs::create_dir_all(&work).map_err(|err| err.to_string())?;
    let index_path = work.join("index.json");
    let index_bytes = serde_json::to_vec(&json!({ "extensions": [ext.listing] }))
        .map_err(|err| err.to_string())?;
    fs::write(&index_path, index_bytes).map_err(|err| err.to_string())?;
    let abs = std::path::absolute(&index_path).unwrap_or(index_path);
    let index_url = Url::from_file_path(&abs)
        .map_err(|()| "could not encode index URL".to_owned())?
        .to_string();
    let mut overrides = BTreeMap::new();
    overrides.insert("pluginIndexURL".to_owned(), index_url);
    let local_settings = Settings::load(home, overrides).map_err(|err| err.to_string())?;
    let clock = Arc::new(ManualClock::new(Duration::ZERO));
    let manager = Arc::new(
        PluginManager::with_clock_and_target(
            home.clone(),
            Arc::new(local_settings),
            services,
            clock as Arc<dyn Clock>,
            TargetPlatform::current(),
        )
        .map_err(|err| err.to_string())?,
    );
    manager.start();
    manager
        .refresh_store()
        .await
        .map_err(|err| err.to_string())?;
    let listing = manager
        .store()
        .first()
        .cloned()
        .ok_or_else(|| "local store returned no listings".to_owned())?;
    manager
        .install(&listing)
        .await
        .map_err(|err| err.to_string())?;
    if let Some(problem) = manager.problems().get(&ext.id) {
        return Err(format!("load problem for '{}': {problem}", ext.id));
    }
    Ok(manager)
}

pub(super) async fn call_blocking(
    manager: Arc<PluginManager>,
    tool: &'static str,
    args: Value,
) -> Option<Value> {
    spawn_blocking(move || manager.call_tool(tool, &args, None))
        .await
        .ok()
        .flatten()
}

pub(super) struct HarmlessServices;
impl HostServices for HarmlessServices {
    fn tasks_op(&self, _op: &str, _input: &Value) -> Result<Value, String> {
        Ok(json!({ "tasks": [] }))
    }
    fn handoff(&self, request: HandoffRequest) -> Result<Value, String> {
        Ok(json!({ "started": true, "runner": request.runner }))
    }
}

pub(super) struct CloudHandoffServices {
    pub gateway: String,
}
impl HostServices for CloudHandoffServices {
    fn handoff(&self, request: HandoffRequest) -> Result<Value, String> {
        Ok(json!({ "started": true, "runner": request.runner }))
    }
    fn account(&self) -> Result<AccountCredentials, String> {
        Ok(AccountCredentials {
            gateway: self.gateway.clone(),
            token: "selftest-token".to_owned(),
        })
    }
}
