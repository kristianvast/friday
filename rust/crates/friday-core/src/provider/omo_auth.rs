use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{Value, json};

use crate::account::{SecretString, permissions};
use crate::env::Env;

use super::error::ProviderError;
use super::omo_lock::{acquire_lock, decode_jwt_exp, owns_lock};

const CHATGPT_PROVIDER: &str = "chatgpt-subscription";
const CHATGPT_CLIENT_ID: &str = "app_EMoamEEZ73f0CkXaXp7hrann";
const REFRESH_TIMEOUT: Duration = Duration::from_secs(8);

#[derive(Debug, Clone)]
pub struct ChatGPTAuth {
    pub access: SecretString,
    pub refresh: SecretString,
    pub account_id: String,
    pub expires: f64,
}

impl ChatGPTAuth {
    pub fn from_entry(entry: Option<&Value>) -> Option<Self> {
        let obj = entry?.as_object()?;
        if obj.get("type").and_then(Value::as_str) != Some("oauth") {
            return None;
        }
        let access = obj
            .get("access")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())?;
        let refresh = obj
            .get("refresh")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())?;
        let account_id = obj
            .get("accountId")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())?;
        let expires = obj.get("expires").and_then(Value::as_f64)?;
        Some(Self {
            access: SecretString::new(access),
            refresh: SecretString::new(refresh),
            account_id: account_id.to_owned(),
            expires,
        })
    }

    pub fn needs_renewal(&self, now: SystemTime) -> bool {
        let now_secs = now
            .duration_since(UNIX_EPOCH)
            .map_or(0.0, |d| d.as_secs_f64());
        let jwt_exp = decode_jwt_exp(self.access.expose());
        let effective = (self.expires / 1000.0).min(jwt_exp.unwrap_or(f64::INFINITY));
        effective <= now_secs + 60.0
    }
}

pub fn default_user_home() -> PathBuf {
    if let Some(reg) = Env::register_home() {
        return PathBuf::from(reg);
    }
    dirs::home_dir().unwrap_or_else(|| PathBuf::from("."))
}

pub fn omo_folder(user_home: &Path) -> PathBuf {
    user_home.join(".omo").join("agent")
}

pub fn auth_file(user_home: &Path) -> PathBuf {
    let raw = omo_folder(user_home).join("auth.json");
    fs::canonicalize(&raw).unwrap_or(raw)
}

pub fn entry(user_home: &Path, provider: &str) -> Option<Value> {
    let bytes = fs::read(auth_file(user_home)).ok()?;
    let root: Value = serde_json::from_slice(&bytes).ok()?;
    root.get(provider).cloned()
}

pub fn google_key(user_home: &Path) -> Option<SecretString> {
    let item = entry(user_home, "google")?;
    if item.get("type").and_then(Value::as_str) != Some("api_key") {
        return None;
    }
    let key = item.get("key").and_then(Value::as_str)?.trim();
    if key.is_empty() || key.starts_with('$') || key.starts_with('!') {
        return None;
    }
    Some(SecretString::new(key))
}

pub fn chatgpt(user_home: &Path) -> Option<ChatGPTAuth> {
    ChatGPTAuth::from_entry(entry(user_home, CHATGPT_PROVIDER).as_ref())
}

pub fn claude_config(user_home: &Path) -> Option<PathBuf> {
    let folder = omo_folder(user_home);
    claude_config_from_entry(entry(user_home, "anthropic-subscription").as_ref(), &folder)
}

pub fn claude_config_from_entry(entry: Option<&Value>, folder: &Path) -> Option<PathBuf> {
    let obj = entry?.as_object()?;
    if obj.get("type").and_then(Value::as_str) != Some("oauth") {
        return None;
    }
    let accounts = obj.get("accounts")?.as_array()?;
    for account in accounts {
        if account.get("signInRequired").is_some_and(|v| !v.is_null()) {
            continue;
        }
        let Some(id) = account.get("dirId").and_then(Value::as_str) else {
            continue;
        };
        if id.is_empty()
            || id == "."
            || id == ".."
            || id.contains('/')
            || id.contains('\\')
            || id.contains('\0')
        {
            continue;
        }
        return Some(folder.join("anthropic-subscription-claude").join(id));
    }
    None
}

/// Sets or removes one provider's entry in omo's auth.json, under omo's lock.
pub async fn set_entry(
    user_home: &Path,
    provider: &str,
    value: Option<Value>,
) -> Result<(), ProviderError> {
    let file = auth_file(user_home);
    let parent = file.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent).map_err(|_| ProviderError::new("Could not save omo's sign-ins."))?;
    let lock = PathBuf::from(format!("{}.lock", file.display()));
    let owner = acquire_lock(&lock).await?;
    let _guard = scopeguard::guard((lock, owner), |(path, stamp)| {
        if owns_lock(&path, stamp) {
            let _removed = fs::remove_dir(&path);
        }
    });
    let mut auth = match fs::read(&file) {
        Ok(bytes) => match serde_json::from_slice::<Value>(&bytes) {
            Ok(Value::Object(map)) => map,
            _ => return Err(ProviderError::new("omo's auth.json is not valid JSON.")),
        },
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => serde_json::Map::new(),
        Err(_) => return Err(ProviderError::new("Could not read omo's sign-ins.")),
    };
    if auth.get(provider) == value.as_ref() {
        return Ok(());
    }
    match value {
        Some(value) => auth.insert(provider.to_owned(), value),
        None => auth.remove(provider),
    };
    save(
        &file,
        &Value::Object(auth),
        "Could not save omo's sign-ins.",
    )
}

pub async fn chatgpt_credentials(
    user_home: &Path,
    token_url: &str,
    http: &reqwest::Client,
) -> Result<ChatGPTAuth, ProviderError> {
    let current =
        chatgpt(user_home).ok_or_else(|| ProviderError::new("Sign in to ChatGPT in omo first."))?;
    if !current.needs_renewal(SystemTime::now()) {
        return Ok(current);
    }

    let file = auth_file(user_home);
    let lock = PathBuf::from(format!("{}.lock", file.display()));
    let owner = acquire_lock(&lock).await?;
    let _guard = scopeguard::guard((lock.clone(), owner), |(path, stamp)| {
        if owns_lock(&path, stamp) {
            let _removed = fs::remove_dir(&path);
        }
    });

    let bytes =
        fs::read(&file).map_err(|_| ProviderError::new("Sign in to ChatGPT in omo first."))?;
    let latest_root: Value = serde_json::from_slice(&bytes)
        .map_err(|_| ProviderError::new("Sign in to ChatGPT in omo first."))?;
    let latest = ChatGPTAuth::from_entry(latest_root.get(CHATGPT_PROVIDER))
        .ok_or_else(|| ProviderError::new("Sign in to ChatGPT in omo first."))?;
    if !latest.needs_renewal(SystemTime::now()) {
        return Ok(latest);
    }

    let body = json!({
        "grant_type": "refresh_token",
        "refresh_token": latest.refresh.expose(),
        "client_id": CHATGPT_CLIENT_ID,
    });
    let response = http
        .post(token_url)
        .timeout(REFRESH_TIMEOUT)
        .header(reqwest::header::CONTENT_TYPE, "application/json")
        .json(&body)
        .send()
        .await
        .map_err(|_| {
            ProviderError::new("Could not renew ChatGPT sign-in. Check your sign-in in omo.")
        })?;
    let status = response.status().as_u16();
    let reply_bytes = response.bytes().await.unwrap_or_default();
    let reply = serde_json::from_slice::<Value>(&reply_bytes).ok();
    let access = reply
        .as_ref()
        .and_then(|v| v.get("access_token"))
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty());
    let lifetime = reply
        .as_ref()
        .and_then(|v| v.get("expires_in"))
        .and_then(Value::as_f64)
        .filter(|&n| n > 0.0);
    let (Some(access), Some(lifetime)) = (access, lifetime) else {
        return Err(ProviderError::with_status(
            "Could not renew ChatGPT sign-in. Check your sign-in in omo.",
            status,
        ));
    };
    if status != 200 {
        return Err(ProviderError::with_status(
            "Could not renew ChatGPT sign-in. Check your sign-in in omo.",
            status,
        ));
    }
    if !owns_lock(&lock, owner) {
        return Err(ProviderError::new("Lost the lock on omo's sign-ins."));
    }
    let next_refresh = reply
        .as_ref()
        .and_then(|v| v.get("refresh_token"))
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| latest.refresh.expose());
    let now_secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64());
    write_chatgpt(&file, access, next_refresh, (now_secs + lifetime) * 1000.0)
}

pub fn write_chatgpt(
    file: &Path,
    access: &str,
    refresh: &str,
    expires: f64,
) -> Result<ChatGPTAuth, ProviderError> {
    let bytes =
        fs::read(file).map_err(|_| ProviderError::new("Could not read ChatGPT sign-in in omo."))?;
    let mut auth: Value = serde_json::from_slice(&bytes)
        .map_err(|_| ProviderError::new("Could not read ChatGPT sign-in in omo."))?;
    let entry = auth
        .get_mut(CHATGPT_PROVIDER)
        .and_then(Value::as_object_mut)
        .ok_or_else(|| ProviderError::new("Could not read ChatGPT sign-in in omo."))?;
    entry.insert("access".to_owned(), Value::String(access.to_owned()));
    entry.insert("refresh".to_owned(), Value::String(refresh.to_owned()));
    #[expect(clippy::cast_possible_truncation, reason = "epoch ms fits in i64")]
    let expires_i64 = expires as i64;
    entry.insert("expires".to_owned(), Value::from(expires_i64));
    let updated = ChatGPTAuth::from_entry(auth.get(CHATGPT_PROVIDER))
        .ok_or_else(|| ProviderError::new("Could not update ChatGPT sign-in in omo."))?;
    save(
        file,
        &auth,
        "Could not save renewed ChatGPT sign-in in omo.",
    )?;
    Ok(updated)
}

fn save(file: &Path, auth: &Value, failure: &str) -> Result<(), ProviderError> {
    let fail = |_| ProviderError::new(failure);
    let output = serde_json::to_vec_pretty(auth).map_err(|_| ProviderError::new(failure))?;
    let parent = file.parent().unwrap_or_else(|| Path::new("."));
    let mut tmp = permissions::create_restricted_temp(parent).map_err(fail)?;
    tmp.write_all(&output).map_err(fail)?;
    tmp.as_file().sync_all().map_err(fail)?;
    tmp.persist(file).map_err(|_| ProviderError::new(failure))?;
    permissions::ensure_owner_only(file).map_err(fail)
}
