use std::time::SystemTime;

use friday_platform::{CharRange, Rect};
use serde::{Deserialize, Serialize};

pub const FIELD_FACE_ENABLED_KEY: &str = "friday.face.besideFields";
pub const MAX_CLARIFY_ROUNDS: usize = 2;
pub const RECENT_WORDS_TTL_SECS: u64 = 15 * 60;
pub const NO_FIELD_MESSAGE: &str =
    "No text field is focused. Ask the user to click into the field first.";
pub const PASSWORD_FIELD_MESSAGE: &str = "Friday doesn’t read password fields.";
pub const EDIT_IDLE_HINT: &str = "This draft · Hold Right Ctrl to dictate";
pub const CLARIFY_HINT: &str = "Enter to apply · Hold Right Ctrl to dictate";
pub const DICTATING_HINT: &str = "Listening · Tap Right Ctrl to send, say nothing to let me guess";
pub const TRANSCRIBING_HINT: &str = "Transcribing locally…";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Scope {
    Reply,
    Selection,
    Ask,
    Edit,
    Draft,
}

impl Scope {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Reply => "reply",
            Self::Selection => "selection",
            Self::Ask => "ask",
            Self::Edit => "edit",
            Self::Draft => "draft",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClarifyTurn {
    pub question: String,
    pub answer: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClarifyMessage {
    pub from_user: bool,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct WriterTarget {
    pub app: String,
    pub text: String,
    pub selection: CharRange,
    pub bounds: Option<Rect>,
    pub paste: bool,
    pub secure: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct WriterRequest {
    pub target: WriterTarget,
    pub instruction: Option<String>,
    pub dictated: bool,
    pub scope: Scope,
    pub range: CharRange,
    pub clarifications: Vec<ClarifyTurn>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Replacement {
    pub text: String,
    pub insert: bool,
    pub erase: usize,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Generation {
    Replace(Replacement),
    Clarify(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WriterOutcome {
    Applied {
        scope: Scope,
        inserted: bool,
        chars: usize,
    },
    Clarifying {
        question: String,
        round: usize,
    },
    Cancelled,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EditBarWords {
    pub text: String,
    pub app: String,
    pub at: SystemTime,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl From<Rect> for UiRect {
    fn from(rect: Rect) -> Self {
        Self {
            x: rect.x,
            y: rect.y,
            width: rect.width,
            height: rect.height,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiPoint {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum FieldFacePhase {
    #[default]
    Idle,
    Connecting,
    Listening,
    Thinking,
    Speaking,
    Acting,
    Error,
}

#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FieldFaceSnapshot {
    pub visible: bool,
    pub anchor: Option<UiRect>,
    pub caret: Option<UiPoint>,
    pub phase: FieldFacePhase,
    pub mic_closed: bool,
    pub mic_level: f32,
    pub out_level: f32,
}

#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum WriterMode {
    #[default]
    Hidden,
    Edit {
        hint: String,
        listening: bool,
        transcribing: bool,
        mic_level: f32,
        clarify_messages: Vec<ClarifyMessage>,
        clarify_question: Option<String>,
    },
    Thinking,
    Status {
        text: String,
    },
}

#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WriterUiSnapshot {
    pub mode: WriterMode,
    pub anchor: Option<UiRect>,
    pub field_face: FieldFaceSnapshot,
}

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum WriterError {
    #[error("{PASSWORD_FIELD_MESSAGE}")]
    PasswordField,
    #[error("{NO_FIELD_MESSAGE}")]
    NoField,
    #[error("The writer is busy in that field.")]
    Busy,
    #[error("No text to write.")]
    EmptyText,
    #[error("{0}")]
    ClarifyLimit(String),
    #[error("{0}")]
    NothingToWrite(String),
    #[error("Friday couldn’t prepare a replacement.")]
    BadOperation,
    #[error("Friday returned no text.")]
    EmptyReply,
    #[error("{0}")]
    Model(String),
    #[error("{0}")]
    Delivery(String),
    #[error("{0}")]
    Speech(String),
}
