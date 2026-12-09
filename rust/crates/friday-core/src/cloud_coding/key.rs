use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};

use serde_json::{Value, json};

use crate::account::permissions;
use crate::provider::omo_auth;

use super::{CloudCodingError, MODELS};

pub fn key_file(user_home: &Path) -> PathBuf {
    user_home.join(".friday").join("cloud-coding.key")
}

pub fn omo_models_file(user_home: &Path) -> PathBuf {
    omo_auth::omo_folder(user_home).join("models.json")
}

pub fn ensure_key(user_home: &Path) -> Result<String, CloudCodingError> {
    let path = key_file(user_home);
    if let Ok(raw) = fs::read_to_string(&path) {
        let trimmed = raw.trim();
        if trimmed.len() == 64 && trimmed.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Ok(trimmed.to_owned());
        }
    }
    let mut bytes = [0u8; 32];
    getrandom::fill(&mut bytes).map_err(|_| CloudCodingError::RandomUnavailable)?;
    let mut secret = String::with_capacity(64);
    for byte in bytes {
        use std::fmt::Write as _;
        let _written = write!(secret, "{byte:02x}");
    }
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    create_private_dir(parent)?;
    let mut tmp =
        permissions::create_restricted_temp(parent).map_err(|source| CloudCodingError::Io {
            path: path.clone(),
            source,
        })?;
    tmp.write_all(secret.as_bytes())
        .map_err(|source| CloudCodingError::Io {
            path: path.clone(),
            source,
        })?;
    tmp.as_file()
        .sync_all()
        .map_err(|source| CloudCodingError::Io {
            path: path.clone(),
            source,
        })?;
    tmp.persist(&path).map_err(|err| CloudCodingError::Io {
        path: path.clone(),
        source: err.error,
    })?;
    permissions::ensure_owner_only(&path)
        .map_err(|source| CloudCodingError::Io { path, source })?;
    Ok(secret)
}

/// omo reads the key from its auth.json (written at registration), so models.json holds no secret.
pub fn provider_entry(port: u16) -> Value {
    let models: Vec<Value> = MODELS
        .iter()
        .map(|model| {
            json!({
                "id": model.id,
                "name": model.name,
                "reasoning": true,
                "input": ["text", "image"],
                "contextWindow": 1_048_576,
                "maxTokens": 65_536,
                "cost": {
                    "input": model.input_cost,
                    "output": model.output_cost,
                    "cacheRead": 0,
                    "cacheWrite": 0,
                }
            })
        })
        .collect();
    json!({
        "baseUrl": format!("http://127.0.0.1:{port}/v1beta"),
        "api": "google-generative-ai",
        "models": models,
    })
}

fn create_private_dir(dir: &Path) -> Result<(), CloudCodingError> {
    fs::create_dir_all(dir).map_err(|source| CloudCodingError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700)).map_err(|source| {
            CloudCodingError::Io {
                path: dir.to_path_buf(),
                source,
            }
        })?;
    }
    Ok(())
}
