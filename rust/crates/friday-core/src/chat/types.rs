use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use thiserror::Error;
use uuid::Uuid;

pub const FAST_MODEL: &str = "gemini-3.8-flash";
pub const THINKING_MODEL: &str = "gemini-helium";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ChatMode {
    Fast,
    #[default]
    Thinking,
}

impl ChatMode {
    pub const fn model(self) -> &'static str {
        match self {
            Self::Fast => FAST_MODEL,
            Self::Thinking => THINKING_MODEL,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ChatRole {
    User,
    Friday,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatSource {
    pub url: String,
    pub title: String,
    #[serde(default)]
    pub site: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub snippet: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatCitation {
    pub text: String,
    #[serde(default)]
    pub sources: Vec<usize>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatFile {
    pub id: String,
    pub name: String,
    pub mime: String,
    #[serde(default)]
    pub size: u64,
    #[serde(default)]
    pub data: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatMessage {
    pub id: String,
    pub role: ChatRole,
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub actions: Vec<String>,
    #[serde(default)]
    pub images: Vec<String>,
    #[serde(default)]
    pub at: f64,
    #[serde(default)]
    pub thought: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub thought_seconds: Option<f64>,
    #[serde(default)]
    pub queries: Vec<String>,
    #[serde(default)]
    pub sources: Vec<ChatSource>,
    #[serde(default)]
    pub citations: Vec<ChatCitation>,
    #[serde(default)]
    pub files: Vec<ChatFile>,
    #[serde(default)]
    pub feedback: i32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<ChatMode>,
    #[serde(default)]
    pub versions: Vec<ChatMessage>,
    #[serde(default)]
    pub version: usize,
}

impl ChatMessage {
    pub fn new(role: ChatRole, text: impl Into<String>) -> Self {
        Self {
            id: new_uuid(),
            role,
            text: text.into(),
            actions: Vec::new(),
            images: Vec::new(),
            at: now_seconds(),
            thought: String::new(),
            thought_seconds: None,
            queries: Vec::new(),
            sources: Vec::new(),
            citations: Vec::new(),
            files: Vec::new(),
            feedback: 0,
            mode: None,
            versions: Vec::new(),
            version: 0,
        }
    }

    pub fn answered(&self) -> bool {
        !self.text.is_empty() || !self.images.is_empty() || !self.files.is_empty()
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatSummary {
    pub id: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub updated: f64,
    #[serde(default)]
    pub pinned: bool,
    #[serde(default)]
    pub archived: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Chat {
    pub id: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub updated: f64,
    #[serde(default)]
    pub pinned: bool,
    #[serde(default)]
    pub archived: bool,
    #[serde(default)]
    pub messages: Vec<ChatMessage>,
}

impl Chat {
    pub fn empty() -> Self {
        Self {
            id: new_uuid(),
            title: String::new(),
            updated: 0.0,
            pinned: false,
            archived: false,
            messages: Vec::new(),
        }
    }

    pub fn summary(&self) -> ChatSummary {
        ChatSummary {
            id: self.id.clone(),
            title: self.title.clone(),
            updated: self.updated,
            pinned: self.pinned,
            archived: self.archived,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatStoreEntry {
    pub summary: ChatSummary,
    #[serde(default)]
    pub base: Option<f64>,
    #[serde(default)]
    pub dirty: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatLine {
    pub id: String,
    pub from_user: bool,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DropProjectContext {
    pub title: String,
    pub path: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatSnapshot {
    pub chat: Chat,
    pub summaries: Vec<ChatSummary>,
    pub replying: bool,
    pub streaming: bool,
    pub action: String,
    pub failure: Option<String>,
    pub reply_id: Option<String>,
    pub mode: ChatMode,
}

impl ChatSnapshot {
    pub fn lines(&self) -> Vec<ChatLine> {
        self.chat
            .messages
            .iter()
            .filter(|m| !m.text.is_empty())
            .map(|m| ChatLine {
                id: m.id.clone(),
                from_user: m.role == ChatRole::User,
                text: m.text.clone(),
            })
            .collect()
    }
}

#[derive(Debug, Error)]
pub enum ChatError {
    #[error("chat message is empty")]
    EmptyMessage,
    #[error("chat storage error: {0}")]
    Storage(String),
    #[error("provider error: {0}")]
    Provider(String),
}

pub fn new_uuid() -> String {
    let mut bytes = [0u8; 16];
    let _filled = getrandom::fill(&mut bytes);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes).hyphenated().to_string()
}

pub fn now_seconds() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}
