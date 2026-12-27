use std::sync::Arc;
use std::time::Duration;

use friday_setup::config::{MEMORY_MODEL, WRITER_MODEL};
use rustls::{ClientConfig, RootCertStore};
use serde_json::{Map, Value};
use url::Url;

use crate::chat::types::FAST_MODEL;

use crate::services::valid_service_url;

use super::error::ProviderError;
use super::types::{Backend, OPENAI_DRIVE_MODEL, ProviderSnapshot};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
const POOL_IDLE_TIMEOUT: Duration = Duration::from_secs(90);

pub fn is_loopback(url: &Url) -> bool {
    url.scheme() == "http" && matches!(url.host_str(), Some("localhost" | "127.0.0.1" | "[::1]"))
}

pub fn normalized_chat_url(raw: &str) -> Option<Url> {
    let trimmed = raw.trim();
    let url = valid_service_url(trimmed)?;
    let text = url.as_str().trim_end_matches('/');
    if text.ends_with("/chat/completions") {
        Url::parse(text).ok()
    } else {
        Url::parse(&format!("{text}/chat/completions")).ok()
    }
}

pub fn validate_loopback_endpoint(raw: &str) -> Option<Url> {
    let url = normalized_chat_url(raw)?;
    if !is_loopback(&url)
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return None;
    }
    Some(url)
}

pub fn is_fast_model(logical: &str) -> bool {
    logical == MEMORY_MODEL || logical == WRITER_MODEL || logical == FAST_MODEL
}

pub fn resolve_model(logical: &str, snapshot: &ProviderSnapshot) -> String {
    match snapshot.backend {
        Backend::Cloud | Backend::Gemini => {
            if is_fast_model(logical) {
                return if snapshot.fast_model.is_empty() {
                    logical.to_owned()
                } else {
                    snapshot.fast_model.clone()
                };
            }
            if logical == "gemini-nano-banana-3" {
                return logical.to_owned();
            }
            if snapshot.chat_model.is_empty() {
                logical.to_owned()
            } else {
                snapshot.chat_model.clone()
            }
        }
        Backend::OpenAI
        | Backend::OpenRouter
        | Backend::Anthropic
        | Backend::OmoChatGPT
        | Backend::OmoClaude => {
            if snapshot.backend == Backend::OpenAI && logical == OPENAI_DRIVE_MODEL {
                return logical.to_owned();
            }
            if is_fast_model(logical) {
                return if snapshot.fast_model.is_empty() {
                    snapshot.backend.default_fast_model().to_owned()
                } else {
                    snapshot.fast_model.clone()
                };
            }
            if snapshot.chat_model.is_empty() {
                snapshot.backend.default_chat_model().to_owned()
            } else {
                snapshot.chat_model.clone()
            }
        }
        Backend::Custom => {
            if is_fast_model(logical) && !snapshot.fast_model.is_empty() {
                return snapshot.fast_model.clone();
            }
            snapshot.chat_model.clone()
        }
    }
}

pub fn needs_gemini_only(logical: &str, body: &Value) -> bool {
    if logical == "gemini-nano-banana-3" {
        return true;
    }
    body.get("tools")
        .and_then(Value::as_array)
        .is_some_and(|tools| {
            tools
                .iter()
                .any(|tool| tool.get("computerUse").is_some_and(|v| !v.is_null()))
        })
}

pub fn reasoning_effort(model: &str) -> Option<&'static str> {
    let rest = model.strip_prefix("gpt-5")?;
    if rest.starts_with('.') && !rest.starts_with(".0") {
        Some("none")
    } else {
        Some("minimal")
    }
}

pub fn normalize_schema(value: &Value) -> Value {
    match value {
        Value::Object(map) => {
            let mut out = Map::with_capacity(map.len());
            for (k, v) in map {
                if k == "type"
                    && let Some(s) = v.as_str()
                {
                    out.insert(k.clone(), Value::String(s.to_ascii_lowercase()));
                } else {
                    out.insert(k.clone(), normalize_schema(v));
                }
            }
            Value::Object(out)
        }
        Value::Array(items) => Value::Array(items.iter().map(normalize_schema).collect()),
        Value::Null | Value::Bool(_) | Value::Number(_) | Value::String(_) => value.clone(),
    }
}

pub fn build_ordinary_http_client() -> Result<reqwest::Client, ProviderError> {
    #[expect(
        deprecated,
        reason = "ring avoids aws-lc-rs cmake/nasm/perl build requirements on Windows"
    )]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let tls_config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|err| ProviderError::new(format!("Could not configure HTTP client: {err}")))?
        .with_root_certificates(roots)
        .with_no_client_auth();

    reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .pool_idle_timeout(POOL_IDLE_TIMEOUT)
        .pool_max_idle_per_host(4)
        .redirect(reqwest::redirect::Policy::none())
        .tls_backend_preconfigured(tls_config)
        .build()
        .map_err(|err| ProviderError::new(format!("Could not configure HTTP client: {err}")))
}
