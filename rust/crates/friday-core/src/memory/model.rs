use std::future::Future;
use std::pin::Pin;

use friday_setup::config::MEMORY_MODEL;
use friday_setup::platform::Platform;
use serde_json::{Value, json};

use crate::memory::error::MemoryError;
use crate::memory::format::take_chars;

pub const DREAM_INTERVAL_SECS: f64 = 12.0 * 3600.0;

pub type ModelFuture<'a> = Pin<Box<dyn Future<Output = Result<Value, MemoryError>> + Send + 'a>>;

pub trait MemoryModel: Send + Sync {
    fn generate<'a>(&'a self, model: &'a str, body: Value) -> ModelFuture<'a>;
}

pub const fn current_platform() -> Platform {
    if cfg!(target_os = "macos") {
        Platform::Mac
    } else if cfg!(target_os = "windows") {
        Platform::Windows
    } else {
        Platform::Linux
    }
}

pub fn gemini_structured_request(instruction: &str, prompt: &str) -> Value {
    json!({
        "systemInstruction": {
            "parts": [{ "text": instruction }]
        },
        "contents": [{
            "role": "user",
            "parts": [{ "text": prompt }]
        }],
        "generationConfig": {
            "responseMimeType": "application/json"
        }
    })
}

pub fn gemini_json_response(payload: &Value) -> Value {
    json!({
        "candidates": [{
            "content": {
                "role": "model",
                "parts": [{ "text": payload.to_string() }]
            }
        }]
    })
}

pub fn extract_structured_reply(model: &str, reply: &Value) -> Result<Value, MemoryError> {
    if let Some(err_obj) = reply.get("error").and_then(Value::as_object) {
        let message = err_obj
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("unknown error");
        return Err(MemoryError::Model(format!("{model}: {message}")));
    }
    let parts = reply
        .get("candidates")
        .and_then(Value::as_array)
        .and_then(|c| c.first())
        .and_then(|c| c.get("content"))
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array);
    let raw = match parts {
        Some(parts) => parts
            .iter()
            .filter(|part| part.get("thought").and_then(Value::as_bool) != Some(true))
            .filter_map(|part| part.get("text").and_then(Value::as_str))
            .collect::<String>(),
        None => String::new(),
    };
    extract_json(&raw).ok_or_else(|| MemoryError::InvalidModelJson {
        model: model.to_owned(),
        snippet: take_chars(&raw, 200),
    })
}

pub fn extract_json(raw: &str) -> Option<Value> {
    let trimmed = raw.trim();
    if let Ok(parsed) = serde_json::from_str::<Value>(trimmed)
        && parsed.is_object()
    {
        return Some(parsed);
    }
    let mut cleaned = trimmed;
    if cleaned.starts_with("```") {
        if let Some(nl) = cleaned.find('\n')
            && let Some(after) = cleaned.get(nl.saturating_add(1)..)
        {
            cleaned = after;
        }
        if let Some(fence) = cleaned.rfind("```")
            && let Some(before) = cleaned.get(..fence)
        {
            cleaned = before;
        }
        cleaned = cleaned.trim();
        if let Ok(parsed) = serde_json::from_str::<Value>(cleaned)
            && parsed.is_object()
        {
            return Some(parsed);
        }
    }
    let start = cleaned.find('{')?;
    let end = cleaned.rfind('}')?;
    if start < end
        && let Some(slice) = cleaned.get(start..=end)
        && let Ok(parsed) = serde_json::from_str::<Value>(slice)
        && parsed.is_object()
    {
        return Some(parsed);
    }
    None
}

pub(super) async fn call_structured(
    model_client: &dyn MemoryModel,
    instruction: &str,
    prompt: &str,
) -> Result<Value, MemoryError> {
    let body = gemini_structured_request(instruction, prompt);
    let raw_reply = model_client.generate(MEMORY_MODEL, body).await?;
    extract_structured_reply(MEMORY_MODEL, &raw_reply)
}
