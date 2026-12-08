use std::collections::BTreeMap;
use std::fs;
use std::io::{ErrorKind, Write as _};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

#[cfg(unix)]
use crate::account::permissions;
use crate::home::FridayHome;

use super::{CloudCodingError, PROVIDER, ensure_key, omo_models_file, provider_entry};

const LEDGER_FILE: &str = "cloud-coding-registration.json";

#[derive(Debug, Clone, Serialize, Deserialize)]
struct RegistrationRecord {
    original: Option<Value>,
}

pub(super) fn register(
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
    let entry = provider_entry(port, &secret);
    let mut config = read_json_object(&models_path)?;
    let mut providers = take_object_field(&mut config, "providers", &models_path)?;

    let mut ledger = load_ledger(home)?;
    let key = user_home.to_string_lossy().into_owned();
    ledger.entry(key).or_insert_with(|| RegistrationRecord {
        original: providers.get(PROVIDER).cloned(),
    });

    providers.insert(PROVIDER.to_owned(), entry);
    config.insert("providers".to_owned(), Value::Object(providers));
    write_json_atomic(&models_path, &Value::Object(config), true)?;
    save_ledger(home, &ledger)?;
    Ok(true)
}

pub(super) fn unregister(home: &FridayHome, user_home: &Path) -> Result<bool, CloudCodingError> {
    let mut ledger = load_ledger(home)?;
    let key = user_home.to_string_lossy().into_owned();
    let models_path = omo_models_file(user_home);
    let record = ledger.remove(&key);

    if record.is_none() && !models_path.is_file() {
        return Ok(false);
    }

    let mut config = read_json_object(&models_path)?;
    let mut providers = take_object_field(&mut config, "providers", &models_path)?;
    let had_entry = providers.contains_key(PROVIDER);

    match record.and_then(|r| r.original) {
        Some(original) => {
            providers.insert(PROVIDER.to_owned(), original);
        }
        None => {
            providers.remove(PROVIDER);
        }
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

fn load_ledger(
    home: &FridayHome,
) -> Result<BTreeMap<String, RegistrationRecord>, CloudCodingError> {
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
    ledger: &BTreeMap<String, RegistrationRecord>,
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
