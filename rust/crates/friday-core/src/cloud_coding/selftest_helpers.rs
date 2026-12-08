use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};
use url::Url;

use crate::account::{Account, AccountConfig, SealedTransport, SystemClock, TokenExchanger};
use crate::env::Env;
use crate::home::FridayHome;
use crate::provider::url_policy::build_ordinary_http_client;
use crate::settings::Settings;

use super::selftest_stub::StubGateway;
use super::{PROVIDER, key_file};

pub(super) fn build_http_client() -> Result<reqwest::Client, String> {
    build_ordinary_http_client().map_err(|e| e.to_string())
}

pub(super) fn build_stub_account(
    home: &FridayHome,
    stub: &StubGateway,
) -> Result<Arc<Account>, String> {
    fs::write(
        home.join("account.json"),
        r#"{"refreshToken":"stub-refresh","email":"coding@example.test"}"#,
    )
    .map_err(|e| e.to_string())?;
    let mut overrides = BTreeMap::new();
    overrides.insert("gatewayURL".to_owned(), format!("http://{}", stub.addr));
    overrides.insert("firebaseAPIKey".to_owned(), "stub-api-key".to_owned());
    let settings = Arc::new(Settings::load(home, overrides).map_err(|e| e.to_string())?);
    settings
        .set_custom_gateway_url(&format!("http://{}", stub.addr))
        .map_err(|e| e.to_string())?;
    let sealed = SealedTransport::from_settings(&settings, true).map_err(|e| e.to_string())?;
    let token_url =
        Url::parse(&format!("http://{}/v1/token", stub.addr)).map_err(|e| e.to_string())?;
    let config = AccountConfig {
        file: home.join("account.json"),
        test_overrides: true,
        sealed,
        token_exchanger: TokenExchanger::new(token_url).map_err(|e| e.to_string())?,
        clock: Arc::new(SystemClock),
        on_change: None,
    };
    Ok(Arc::new(Account::with_config(settings, config)))
}

pub(super) async fn post(
    client: &reqwest::Client,
    port: u16,
    path: &str,
    key: &str,
    body: &Value,
) -> (u16, String) {
    let url = format!("http://127.0.0.1:{port}/v1beta/models/{path}");
    let Ok(resp) = client
        .post(url)
        .header("x-goog-api-key", key)
        .json(body)
        .send()
        .await
    else {
        return (0, String::new());
    };
    let status = resp.status().as_u16();
    let text = resp.text().await.unwrap_or_default();
    (status, text)
}

pub(super) fn extract_text(raw: &str) -> String {
    serde_json::from_str::<Value>(raw)
        .ok()
        .and_then(|v| {
            v.get("candidates")?
                .get(0)?
                .get("content")?
                .get("parts")?
                .get(0)?
                .get("text")?
                .as_str()
                .map(str::to_owned)
        })
        .unwrap_or_default()
}

pub(super) fn read_providers(path: &Path) -> Value {
    fs::read(path)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
        .and_then(|root| root.get("providers").cloned())
        .unwrap_or_else(|| json!({}))
}

pub(super) fn check_key_permissions(user_home: &Path) -> bool {
    let path = key_file(user_home);
    if !path.is_file() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::metadata(&path).is_ok_and(|meta| meta.permissions().mode() & 0o777 == 0o600)
    }
    #[cfg(not(unix))]
    {
        true
    }
}

pub(super) fn find_omo_bin() -> Option<PathBuf> {
    if let Some(override_bin) = Env::omo_bin() {
        let p = PathBuf::from(override_bin);
        if p.is_file() {
            return Some(p);
        }
    }
    if let Some(home) = dirs::home_dir() {
        for rel in [".local/bin/omo", ".local/bin/omo.exe"] {
            let p = home.join(rel);
            if p.is_file() {
                return Some(p);
            }
        }
    }
    if let Some(local_app) = std::env::var_os("LOCALAPPDATA") {
        let p = PathBuf::from(local_app)
            .join("Programs")
            .join("omo")
            .join("omo.exe");
        if p.is_file() {
            return Some(p);
        }
    }
    for fixed in ["/opt/homebrew/bin/omo", "/usr/local/bin/omo"] {
        let p = PathBuf::from(fixed);
        if p.is_file() {
            return Some(p);
        }
    }
    None
}

pub(super) async fn run_omo_check(omo: &Path, cwd: &Path, engine_dir: &Path) -> bool {
    let model = format!("{PROVIDER}/gemini-4-neon");
    let mut cmd = tokio::process::Command::new(omo);
    for (k, _) in std::env::vars() {
        if k.starts_with("SENPI_") || k.starts_with("PI_") || k.starts_with("OMO_") {
            cmd.env_remove(&k);
        }
    }
    cmd.args(["-p", "--model", &model, "Reply with the single word OK."])
        .current_dir(cwd)
        .env("OMO_CODING_AGENT_DIR", engine_dir);
    let Ok(Ok(output)) = tokio::time::timeout(Duration::from_secs(90), cmd.output()).await else {
        return false;
    };
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        let tail: String = stderr
            .chars()
            .rev()
            .take(800)
            .collect::<String>()
            .chars()
            .rev()
            .collect();
        eprintln!("{tail}");
        return false;
    }
    let stdout = String::from_utf8_lossy(&output.stdout);
    stdout.to_ascii_uppercase().contains("OK")
}
