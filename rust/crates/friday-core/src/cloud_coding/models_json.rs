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

async fn set_key(user_home: &Path, key: Option<Value>) -> Result<(), CloudCodingError> {
    omo_auth::set_entry(user_home, PROVIDER, key)
        .await
        .map_err(|err| CloudCodingError::Auth(err.to_string()))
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
    let mut config = read_json_object(&models_path)?;
    let mut providers = take_object_field(&mut config, "providers", &models_path)?;

    // The ledger only marks homes Friday registered in: `friday-cloud` is Friday's own entry, so
    // sign-out removes it rather than restoring an older one (older ledgers kept that copy here).
    let mut ledger = load_ledger(home)?;
    ledger.insert(user_home.to_string_lossy().into_owned(), json!({}));

    providers.insert(PROVIDER.to_owned(), provider_entry(port));
    config.insert("providers".to_owned(), Value::Object(providers));
    write_json_atomic(&models_path, &Value::Object(config), true)?;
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

    let mut config = read_json_object(&models_path)?;
    let mut providers = take_object_field(&mut config, "providers", &models_path)?;
    let had_entry = providers.remove(PROVIDER).is_some();
    if record.is_some() || had_entry {
        set_key(user_home, None).await?;
    }

    if had_entry || models_path.is_file() {
        config.insert("providers".to_owned(), Value::Object(providers));
        write_json_atomic(&models_path, &Value::Object(config), false)?;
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
