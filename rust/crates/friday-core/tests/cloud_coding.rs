mod common;
#[path = "common/http.rs"]
mod http;

use std::collections::BTreeMap;
use std::fs;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use friday_core::account::{Account, AccountConfig, Clock, SealedTransport, TokenExchanger};
use friday_core::cloud_coding::{
    CloudCodingController, CloudCodingServer, PROVIDER, ensure_key, key_file, omo_models_file,
    register_in_omo, unregister_from_omo,
};
use friday_core::provider::url_policy::build_ordinary_http_client;
use friday_core::{FridayHome, Settings};
use serde_json::{Value, json};
use tempfile::TempDir;
use url::Url;

use common::{FakeClock, TestResult};
use http::{MockHttpServer, spawn_http_mock};

struct SeenCall {
    method: String,
    path: String,
    auth: String,
    body: Value,
}

fn build_account(
    home: &FridayHome,
    gateway: &MockHttpServer,
    token_srv: &MockHttpServer,
) -> Result<Arc<Account>, Box<dyn std::error::Error>> {
    fs::write(
        home.join("account.json"),
        r#"{"refreshToken":"test-refresh","email":"dev@example.test"}"#,
    )?;
    let mut overrides = BTreeMap::new();
    overrides.insert("gatewayURL".to_owned(), format!("http://{}", gateway.addr));
    overrides.insert("firebaseAPIKey".to_owned(), "test-key".to_owned());
    let settings = Arc::new(Settings::load(home, overrides)?);
    settings.set_custom_gateway_url(&format!("http://{}", gateway.addr))?;
    let sealed = SealedTransport::from_settings(&settings, true)?;
    let token_url = Url::parse(&format!("http://{}/v1/token", token_srv.addr))?;
    let fake_clock = Arc::new(FakeClock::new(1_800_000_000));
    fake_clock.advance(Duration::from_secs(1));
    let clock: Arc<dyn Clock> = fake_clock;
    Ok(Arc::new(Account::with_config(
        settings,
        AccountConfig {
            file: home.join("account.json"),
            test_overrides: true,
            sealed,
            token_exchanger: TokenExchanger::new(token_url)?,
            clock,
            on_change: None,
        },
    )))
}

async fn spawn_token_srv() -> Result<MockHttpServer, Box<dyn std::error::Error>> {
    spawn_http_mock(Arc::new(|_| {
        let body = json!({
            "id_token": "friday-secret-token",
            "refresh_token": "test-refresh",
            "expires_in": "3600",
        });
        (200, body.to_string())
    }))
    .await
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn rejects_wrong_key_unlisted_model_and_bad_body() -> TestResult {
    let gateway = spawn_http_mock(Arc::new(|_| (200, "{}".to_owned()))).await?;
    let token_srv = spawn_token_srv().await?;
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let user_home = dir.path().join("user-home");
    let server =
        CloudCodingServer::start(build_account(&home, &gateway, &token_srv)?, &user_home, 0)
            .await?;
    let secret = ensure_key(&user_home)?;
    let base = format!("http://127.0.0.1:{}/v1beta/models", server.port());
    assert_eq!(secret.len(), 64);
    assert!(key_file(&user_home).is_file());
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        assert_eq!(
            fs::metadata(key_file(&user_home))?.permissions().mode() & 0o777,
            0o600
        );
    }

    let client = build_ordinary_http_client()?;
    let prompt = json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] });
    let wrong = client
        .post(format!("{base}/gemini-4-neon:generateContent"))
        .header("x-goog-api-key", "wrong-key")
        .json(&prompt)
        .send()
        .await?;
    assert_eq!(wrong.status().as_u16(), 401);

    let unlisted = client
        .post(format!("{base}/gemini-3.8-flash:generateContent"))
        .header("x-goog-api-key", &secret)
        .json(&prompt)
        .send()
        .await?;
    assert_eq!(unlisted.status().as_u16(), 404);

    let bad = client
        .post(format!("{base}/gemini-4-neon:generateContent"))
        .header("x-goog-api-key", &secret)
        .body("not-json")
        .send()
        .await?;
    assert_eq!(bad.status().as_u16(), 400);
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn forwards_generate_and_429_with_pot_coding() -> TestResult {
    let seen: Arc<Mutex<Vec<SeenCall>>> = Arc::new(Mutex::new(Vec::new()));
    let seen_gw = Arc::clone(&seen);
    let gateway = spawn_http_mock(Arc::new(move |req| {
        let body: Value = serde_json::from_str(&req.body).unwrap_or(Value::Null);
        let auth = req.headers.get("authorization").cloned().unwrap_or_default();
        if let Ok(mut guard) = seen_gw.lock() {
            guard.push(SeenCall { method: req.method, path: req.path, auth, body });
        }
        if req.body.contains("QUOTA_LIMIT") {
            return (429, json!({ "error": { "message": "Monthly coding pot exhausted" } }).to_string());
        }
        (200, json!({ "candidates": [{ "content": { "role": "model", "parts": [{ "text": "OK" }] } }] }).to_string())
    }))
    .await?;
    let token_srv = spawn_token_srv().await?;
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let user_home = dir.path().join("user-home");
    let server =
        CloudCodingServer::start(build_account(&home, &gateway, &token_srv)?, &user_home, 0)
            .await?;
    let secret = ensure_key(&user_home)?;
    let base = format!("http://127.0.0.1:{}/v1beta/models", server.port());
    let client = build_ordinary_http_client()?;

    let via_query = client
        .post(format!(
            "{base}/gemini-4-hydrogen:generateContent?key={secret}"
        ))
        .json(&json!({ "contents": [{ "role": "user", "parts": [{ "text": "hi" }] }] }))
        .send()
        .await?;
    assert_eq!(via_query.status().as_u16(), 200);

    let quota = client
        .post(format!("{base}/gemini-4-neon:generateContent"))
        .header("x-goog-api-key", &secret)
        .json(&json!({ "contents": [{ "parts": [{ "text": "QUOTA_LIMIT" }] }] }))
        .send()
        .await?;
    assert_eq!(quota.status().as_u16(), 429);
    let quota_json: Value = quota.json().await?;
    assert_eq!(
        quota_json
            .get("error")
            .and_then(|e| e.get("status"))
            .and_then(Value::as_str),
        Some("RESOURCE_EXHAUSTED")
    );

    let recorded = seen.lock().map_err(|e| e.to_string())?;
    let first = recorded.first().ok_or("missing first call")?;
    let second = recorded.get(1).ok_or("missing second call")?;
    assert_eq!(
        (recorded.len(), first.method.as_str(), first.path.as_str()),
        (2, "POST", "/v1/generate")
    );
    assert_eq!(first.auth, "Bearer friday-secret-token");
    assert_eq!(
        first.body.get("pot").and_then(Value::as_str),
        Some("coding")
    );
    assert_eq!(
        first.body.get("model").and_then(Value::as_str),
        Some("gemini-4-hydrogen")
    );
    assert_eq!(
        first.body.get("stream").and_then(Value::as_bool),
        Some(false)
    );
    assert_eq!(
        second.body.get("model").and_then(Value::as_str),
        Some("gemini-4-neon")
    );
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn models_json_and_controller_lifecycle_preserve_other_providers() -> TestResult {
    let gateway = spawn_http_mock(Arc::new(|_| (200, "{}".to_owned()))).await?;
    let token_srv = spawn_token_srv().await?;
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let user_home = dir.path().join("user-home");
    let models_path = omo_models_file(&user_home);
    fs::create_dir_all(models_path.parent().ok_or("parent")?)?;

    let auth_path = models_path.with_file_name("auth.json");
    let old_fc = json!({ "baseUrl": "http://127.0.0.1:9999/v1beta", "apiKey": "old" });
    let seed = json!({ "providers": { "ollama": { "apiKey": "ollama" }, "friday-cloud": old_fc } });
    fs::write(&models_path, seed.to_string())?;
    fs::write(
        &auth_path,
        json!({ "google": { "type": "api_key", "key": "g" } }).to_string(),
    )?;
    assert!(register_in_omo(&home, &user_home, 47219).await?);
    let reg: Value = serde_json::from_slice(&fs::read(&models_path)?)?;
    let auth: Value = serde_json::from_slice(&fs::read(&auth_path)?)?;
    assert_eq!(
        reg.pointer("/providers/friday-cloud/baseUrl")
            .and_then(Value::as_str),
        Some("http://127.0.0.1:47219/v1beta")
    );
    assert!(reg.pointer("/providers/friday-cloud/apiKey").is_none());
    assert_eq!(
        auth.pointer("/friday-cloud/key").and_then(Value::as_str),
        Some(ensure_key(&user_home)?.as_str())
    );
    assert!(auth.pointer("/google").is_some());
    assert!(unregister_from_omo(&home, &user_home).await?);
    let removed: Value = serde_json::from_slice(&fs::read(&models_path)?)?;
    let auth_after: Value = serde_json::from_slice(&fs::read(&auth_path)?)?;
    assert!(removed.pointer("/providers/friday-cloud").is_none());
    assert!(auth_after.pointer("/friday-cloud").is_none());
    assert!(auth_after.pointer("/google").is_some());

    fs::write(
        &models_path,
        json!({ "providers": { "ollama": { "apiKey": "ollama" } } }).to_string(),
    )?;
    let taken = std::net::TcpListener::bind(("127.0.0.1", 0))?;
    let taken_port = taken.local_addr()?.port();
    let controller = CloudCodingController::with_paths(
        build_account(&home, &gateway, &token_srv)?,
        home,
        user_home,
        taken_port,
    );
    controller.sync_for_signed_in(true).await;
    let after_in: Value = serde_json::from_slice(&fs::read(&models_path)?)?;
    let base_url = after_in
        .pointer(&format!("/providers/{PROVIDER}/baseUrl"))
        .and_then(Value::as_str)
        .ok_or("friday-cloud baseUrl")?;
    let bound_port = Url::parse(base_url)?.port().ok_or("port")?;
    assert_ne!(bound_port, taken_port);
    tokio::net::TcpStream::connect(("127.0.0.1", bound_port)).await?;
    controller.sync_for_signed_in(false).await;
    let after_out: Value = serde_json::from_slice(&fs::read(&models_path)?)?;
    assert!(
        after_out
            .pointer(&format!("/providers/{PROVIDER}"))
            .is_none()
    );
    assert!(
        after_out
            .pointer("/providers/ollama")
            .is_some_and(Value::is_object)
    );
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn casual_copies_get_the_key_and_port_too() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let user_home = dir.path().join("user-home");
    let models_path = omo_models_file(&user_home);
    fs::create_dir_all(models_path.parent().ok_or("parent")?)?;
    let casual = user_home.join(".friday").join("agents").join("casual");
    fs::create_dir_all(&casual)?;
    let chatgpt = json!({ "chatgpt-subscription": { "type": "oauth", "access": "a" } });
    fs::write(casual.join("auth.json"), chatgpt.to_string())?;
    fs::write(
        casual.join("models.json"),
        json!({ "providers": {} }).to_string(),
    )?;

    assert!(register_in_omo(&home, &user_home, 51234).await?);
    let auth: Value = serde_json::from_slice(&fs::read(casual.join("auth.json"))?)?;
    let models: Value = serde_json::from_slice(&fs::read(casual.join("models.json"))?)?;
    assert_eq!(
        auth.pointer("/friday-cloud/key").and_then(Value::as_str),
        Some(ensure_key(&user_home)?.as_str())
    );
    assert!(auth.pointer("/chatgpt-subscription").is_some());
    assert_eq!(
        models
            .pointer("/providers/friday-cloud/baseUrl")
            .and_then(Value::as_str),
        Some("http://127.0.0.1:51234/v1beta")
    );

    assert!(unregister_from_omo(&home, &user_home).await?);
    let auth: Value = serde_json::from_slice(&fs::read(casual.join("auth.json"))?)?;
    let models: Value = serde_json::from_slice(&fs::read(casual.join("models.json"))?)?;
    assert!(auth.pointer("/friday-cloud").is_none());
    assert!(auth.pointer("/chatgpt-subscription").is_some());
    assert!(models.pointer("/providers/friday-cloud").is_none());
    Ok(())
}
