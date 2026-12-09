use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use friday_setup::config::CODING_PORT;
use serde_json::{Value, json};

use crate::account::Account;
use crate::env::Env;
use crate::home::FridayHome;
use crate::provider::omo_auth;

use super::selftest_helpers::{
    build_http_client, build_stub_account, check_key_permissions, extract_text, find_omo_bin, post,
    read_providers, run_omo_check,
};
use super::selftest_stub::StubGateway;
use super::{
    CloudCodingServer, PROVIDER, ensure_key, omo_models_file, register_in_omo, unregister_from_omo,
};

pub async fn selftest(home: &FridayHome) -> bool {
    let mut passed = true;
    let mut check = |name: &str, ok: bool| {
        println!("{} {name}", if ok { "ok" } else { "FAIL" });
        passed = passed && ok;
    };

    let user_home = Env::register_home().map_or_else(|| home.join("register-home"), PathBuf::from);
    let Ok(stub) = StubGateway::start().await else {
        check("starts stub gateway", false);
        return false;
    };
    let Ok(account) = build_stub_account(home, &stub) else {
        check("creates signed-in stub account", false);
        return false;
    };
    let Ok(mut server) = CloudCodingServer::start(Arc::clone(&account), &user_home, 0).await else {
        check("listens on loopback", false);
        return false;
    };
    let Ok(secret) = ensure_key(&user_home) else {
        check("reads coding key", false);
        return false;
    };
    let port = server.port();
    check("coding key is 64 hex chars", secret.len() == 64);
    check("coding key permissions", check_key_permissions(&user_home));

    check_http_forwarding(&stub, port, &secret, &mut check).await;
    check_omo_registration(
        home,
        &user_home,
        port,
        &secret,
        &account,
        &mut server,
        &mut check,
    )
    .await;
    passed
}

async fn check_http_forwarding(
    stub: &StubGateway,
    port: u16,
    secret: &str,
    check: &mut impl FnMut(&str, bool),
) {
    let Ok(client) = build_http_client() else {
        check("builds http client", false);
        return;
    };
    let prompt = json!({
        "contents": [{ "role": "user", "parts": [{ "text": "Reply with the single word OK." }] }]
    });

    let (status, _) = post(
        &client,
        port,
        "gemini-4-neon:generateContent",
        "wrong",
        &prompt,
    )
    .await;
    check("a wrong key is refused", status == 401);

    let (status, _) = post(
        &client,
        port,
        "gemini-3.8-flash:generateContent",
        secret,
        &prompt,
    )
    .await;
    check("other models are refused", status == 404);

    let (status, body) = post(
        &client,
        port,
        "gemini-4-neon:streamGenerateContent?alt=sse",
        secret,
        &prompt,
    )
    .await;
    check(
        "streams Neon from Friday Cloud",
        status == 200 && body.starts_with("data:") && body.to_ascii_uppercase().contains("OK"),
    );

    let (status, body) = post(
        &client,
        port,
        "gemini-4-hydrogen:generateContent",
        secret,
        &prompt,
    )
    .await;
    check(
        "answers Hydrogen in one reply",
        status == 200 && extract_text(&body).to_ascii_uppercase().contains("OK"),
    );

    let quota_prompt = json!({
        "contents": [{ "role": "user", "parts": [{ "text": "TRIGGER_429" }] }]
    });
    let (status, body) = post(
        &client,
        port,
        "gemini-4-neon:generateContent",
        secret,
        &quota_prompt,
    )
    .await;
    check(
        "passes through 429 quota errors",
        status == 429 && body.contains("RESOURCE_EXHAUSTED"),
    );

    let calls = stub.calls();
    let forwarded_ok = calls.len() >= 3
        && calls.iter().all(|c| {
            c.pot.as_deref() == Some("coding")
                && c.auth.as_deref() == Some("Bearer stub-coding-token")
        })
        && calls
            .first()
            .is_some_and(|c| c.model.as_deref() == Some("gemini-4-neon") && c.stream == Some(true))
        && calls.get(1).is_some_and(|c| {
            c.model.as_deref() == Some("gemini-4-hydrogen") && c.stream == Some(false)
        });
    check("forwards with pot coding and Friday token", forwarded_ok);
}

async fn check_omo_registration(
    home: &FridayHome,
    user_home: &Path,
    port: u16,
    secret: &str,
    account: &Account,
    server: &mut CloudCodingServer,
    check: &mut impl FnMut(&str, bool),
) {
    let models_path = omo_models_file(user_home);
    if let Some(parent) = models_path.parent() {
        let _mk = fs::create_dir_all(parent);
    }
    let seed = json!({
        "providers": {
            "ollama": {
                "baseUrl": "http://localhost:11434/v1",
                "api": "openai-completions",
                "apiKey": "ollama"
            }
        }
    });
    let _wrote = fs::write(&models_path, seed.to_string());

    let reg_ok = register_in_omo(home, user_home, CODING_PORT)
        .await
        .unwrap_or(false);
    let providers = read_providers(&models_path);
    let entry = providers.get(PROVIDER);
    let expected_url = format!("http://127.0.0.1:{CODING_PORT}/v1beta");
    let stored_key = || {
        omo_auth::entry(user_home, PROVIDER)
            .and_then(|e| e.get("key").and_then(Value::as_str).map(str::to_owned))
    };
    check(
        "registers friday-cloud in omo's models.json, its key only in auth.json",
        reg_ok
            && entry.and_then(|e| e.get("baseUrl")).and_then(Value::as_str)
                == Some(expected_url.as_str())
            && entry.and_then(|e| e.get("apiKey")).is_none()
            && stored_key().as_deref() == Some(secret)
            && providers.get("ollama").is_some(),
    );

    if let Some(omo) = find_omo_bin()
        && let Some(mut local_entry) = entry.cloned()
    {
        let engine = user_home.join("omo-engine");
        let _mk = fs::create_dir_all(&engine);
        if let Some(obj) = local_entry.as_object_mut() {
            obj.insert(
                "baseUrl".to_owned(),
                Value::String(format!("http://127.0.0.1:{port}/v1beta")),
            );
        }
        let engine_models = json!({ "providers": { PROVIDER: local_entry } });
        let _wrote = fs::write(engine.join("models.json"), engine_models.to_string());
        let engine_auth = json!({ PROVIDER: { "type": "api_key", "key": secret } });
        let _wrote = fs::write(engine.join("auth.json"), engine_auth.to_string());
        let omo_ok = run_omo_check(&omo, user_home, &engine).await;
        check("omo answers on friday-cloud/gemini-4-neon", omo_ok);
    } else {
        println!("skip omo run: no omo installed");
    }

    let sign_out_ok = account.sign_out().is_ok();
    server.stop();
    let unreg_ok = unregister_from_omo(home, user_home).await.unwrap_or(false);
    let key_removed = stored_key().is_none();
    let providers_after = read_providers(&models_path);
    check(
        "removes friday-cloud and its key on sign-out and keeps the rest",
        sign_out_ok
            && unreg_ok
            && key_removed
            && providers_after.get(PROVIDER).is_none()
            && providers_after.get("ollama").is_some(),
    );
}
