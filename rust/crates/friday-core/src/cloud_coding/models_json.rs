use std::collections::BTreeMap;
use std::fs;
use std::io::{ErrorKind, Write as _};
use std::path::{Path, PathBuf};

use serde_json::{Map, Value, json};

#[cfg(unix)]
use crate::account::permissions;
use crate::home::FridayHome;
use crate::provider::omo_auth;

use super::{CloudCodingError, PROVIDER, ensure_key, omo_models_file, provider_entry};

const LEDGER_FILE: &str = "cloud-coding-registration.json";

/// Casual's own copy of an omo file. On Windows Friday Chat shares omo's files with Casual as copies
/// it syncs newest-wins at session start (Mac and Linux use symlinks), so a copy without
/// `friday-cloud` could win over omo's file and drop the key or the port; Friday writes both.
fn casual_copy(user_home: &Path, name: &str) -> Option<PathBuf> {
    let path = user_home
        .join(".friday")
        .join("agents")
        .join("casual")
        .join(name);
    fs::symlink_metadata(&path)
        .is_ok_and(|meta| meta.is_file())
        .then_some(path)
}

async fn set_key(user_home: &Path, key: Option<Value>) -> Result<(), CloudCodingError> {
    let files =
        std::iter::once(omo_auth::auth_file(user_home)).chain(casual_copy(user_home, "auth.json"));
    for file in files {
        omo_auth::set_entry(&file, PROVIDER, key.clone())
            .await
            .map_err(|err| CloudCodingError::Auth(err.to_string()))?;
    }
    Ok(())
}

fn set_provider(path: &Path, entry: Option<Value>) -> Result<bool, CloudCodingError> {
    let mut config = read_json_object(path)?;
    let mut providers = take_object_field(&mut config, "providers", path)?;
    let had_entry = providers.contains_key(PROVIDER);
    let restrict = entry.is_some();
    match entry {
        Some(entry) => providers.insert(PROVIDER.to_owned(), entry),
        None => providers.remove(PROVIDER),
    };
    config.insert("providers".to_owned(), Value::Object(providers));
    write_json_atomic(path, &Value::Object(config), restrict)?;
    Ok(had_entry)
}

pub(super) async fn register(
    home: &FridayHome,
    user_home: &Path,
    port: u16,
) -> Result<bool, CloudCodingError> {
    let models_path = omo_models_file(user_home);
    let Some(agent_dir) = models_path.parent() else {
        return Ok(false);
    };
    if !agent_dir.is_dir() {
        return Ok(false);
    }

    let secret = ensure_key(user_home)?;
    set_key(user_home, Some(json!({ "type": "api_key", "key": secret }))).await?;

    // The ledger only marks homes Friday registered in: `friday-cloud` is Friday's own entry, so
    // sign-out removes it rather than restoring an older one (older ledgers kept that copy here).
    let mut ledger = load_ledger(home)?;
    ledger.insert(user_home.to_string_lossy().into_owned(), json!({}));

    set_provider(&models_path, Some(provider_entry(port)))?;
    if let Some(copy) = casual_copy(user_home, "models.json") {
        set_provider(&copy, Some(provider_entry(port)))?;
    }
    save_ledger(home, &ledger)?;
    Ok(true)
}

pub(super) async fn unregister(
    home: &FridayHome,
    user_home: &Path,
) -> Result<bool, CloudCodingError> {
    let mut ledger = load_ledger(home)?;
    let key = user_home.to_string_lossy().into_owned();
    let models_path = omo_models_file(user_home);
    let record = ledger.remove(&key);

    if record.is_none() && !models_path.is_file() {
        return Ok(false);
    }

    let had_entry = models_path.is_file() && set_provider(&models_path, None)?;
    if let Some(copy) = casual_copy(user_home, "models.json") {
        set_provider(&copy, None)?;
    }
    if record.is_some() || had_entry {
        set_key(user_home, None).await?;
    }
    save_ledger(home, &ledger)?;
    Ok(had_entry)
}

fn ledger_path(home: &FridayHome) -> PathBuf {
    home.join(LEDGER_FILE)
}

fn load_ledger(home: &FridayHome) -> Result<BTreeMap<String, Value>, CloudCodingError> {
    let path = ledger_path(home);
    match fs::read(&path) {
        Ok(bytes) => {
            serde_json::from_slice(&bytes).map_err(|source| CloudCodingError::Json { path, source })
        }
        Err(err) if err.kind() == ErrorKind::NotFound => Ok(BTreeMap::new()),
        Err(source) => Err(CloudCodingError::Io { path, source }),
    }
}

fn save_ledger(
    home: &FridayHome,
    ledger: &BTreeMap<String, Value>,
) -> Result<(), CloudCodingError> {
    let path = ledger_path(home);
    if ledger.is_empty() {
        match fs::remove_file(&path) {
            Ok(()) => return Ok(()),
            Err(err) if err.kind() == ErrorKind::NotFound => return Ok(()),
            Err(source) => return Err(CloudCodingError::Io { path, source }),
        }
    }
    let value = serde_json::to_value(ledger).map_err(|source| CloudCodingError::Json {
        path: path.clone(),
        source,
    })?;
    write_json_atomic(&path, &value, false)
}

fn read_json_object(path: &Path) -> Result<Map<String, Value>, CloudCodingError> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) if err.kind() == ErrorKind::NotFound => return Ok(Map::new()),
        Err(source) => {
            return Err(CloudCodingError::Io {
                path: path.to_path_buf(),
                source,
            });
        }
    };
    let parsed: Value =
        serde_json::from_slice(&bytes).map_err(|source| CloudCodingError::Json {
            path: path.to_path_buf(),
            source,
        })?;
    match parsed {
        Value::Object(map) => Ok(map),
        _ => Err(CloudCodingError::InvalidShape {
            path: path.to_path_buf(),
        }),
    }
}

fn take_object_field(
    root: &mut Map<String, Value>,
    field: &str,
    path: &Path,
) -> Result<Map<String, Value>, CloudCodingError> {
    match root.remove(field) {
        None => Ok(Map::new()),
        Some(Value::Object(map)) => Ok(map),
        Some(_) => Err(CloudCodingError::InvalidShape {
            path: path.to_path_buf(),
        }),
    }
}

fn write_json_atomic(
    path: &Path,
    value: &Value,
    restrict_unix: bool,
) -> Result<(), CloudCodingError> {
    let mut output = serde_json::to_vec_pretty(value).map_err(|source| CloudCodingError::Json {
        path: path.to_path_buf(),
        source,
    })?;
    output.push(b'\n');
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent).map_err(|source| CloudCodingError::Io {
        path: parent.to_path_buf(),
        source,
    })?;
    let mut tmp =
        tempfile::NamedTempFile::new_in(parent).map_err(|source| CloudCodingError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    tmp.write_all(&output)
        .map_err(|source| CloudCodingError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    tmp.as_file()
        .sync_all()
        .map_err(|source| CloudCodingError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    tmp.persist(path).map_err(|err| CloudCodingError::Io {
        path: path.to_path_buf(),
        source: err.error,
    })?;
    if restrict_unix {
        #[cfg(unix)]
        permissions::ensure_owner_only(path).map_err(|source| CloudCodingError::Io {
            path: path.to_path_buf(),
            source,
        })?;
    }
    Ok(())
}
