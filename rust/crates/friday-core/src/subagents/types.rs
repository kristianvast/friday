use std::collections::BTreeMap;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::agent_bridge::format::parse_questions;
use crate::agent_bridge::types::{IslandPromptItem, PromptAnswer, PromptOption, PromptQuestion};

pub use super::ports::{
    CommandRunner, ConsentPrompter, HeadObserver, PluginTurnRunner, ScreenshotCapturer,
    SubagentFuture, SubagentSummarizer,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Stage {
    Working,
    Question,
    Result,
    Problem,
}

impl Stage {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Working => "working",
            Self::Question => "question",
            Self::Result => "result",
            Self::Problem => "problem",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Job {
    pub id: String,
    pub title: String,
    pub agent: String,
    pub stage: Stage,
    #[serde(default)]
    pub summary: String,
    #[serde(default)]
    pub questions: Vec<PromptQuestion>,
    #[serde(default, rename = "threadID")]
    pub thread_id: String,
    #[serde(default, rename = "runID")]
    pub run_id: Option<String>,
    #[serde(default, rename = "requestID")]
    pub request_id: String,
    #[serde(default)]
    pub approval: bool,
    pub goal: String,
    pub folder: String,
    pub last_ask: String,
    #[serde(default)]
    pub runner: Option<String>,
    #[serde(default)]
    pub read: Option<bool>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DropProject {
    pub title: String,
    pub path: String,
    #[serde(default)]
    pub icon_path: Option<String>,
    #[serde(default)]
    pub emoji: Option<String>,
    #[serde(default)]
    pub letters: Option<String>,
    #[serde(default)]
    pub color: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AgentTurn {
    pub thread_id: String,
    pub status: String,
    pub reply: String,
    pub error: String,
    pub request_id: String,
    pub approval: bool,
    pub questions: Vec<PromptQuestion>,
}

impl AgentTurn {
    pub fn simple(status: &str, reply: &str, error: &str) -> Self {
        Self {
            thread_id: String::new(),
            status: status.to_owned(),
            reply: reply.to_owned(),
            error: error.to_owned(),
            request_id: String::new(),
            approval: false,
            questions: Vec::new(),
        }
    }

    pub fn from_json(json: &Value) -> Self {
        let mut turn = Self {
            thread_id: str_field(json, "threadId"),
            status: json
                .get("status")
                .and_then(Value::as_str)
                .unwrap_or("failed")
                .to_owned(),
            reply: str_field(json, "reply"),
            error: str_field(json, "error"),
            request_id: String::new(),
            approval: false,
            questions: Vec::new(),
        };
        let first_req = json
            .get("pendingRequests")
            .and_then(Value::as_array)
            .and_then(|arr| arr.first());
        if let Some(req) = first_req {
            turn.read_request(req);
        }
        turn
    }

    pub fn read_request(&mut self, request: &Value) {
        self.request_id = str_field(request, "requestId");
        let raw_questions = request
            .get("questions")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or_default();
        self.questions = parse_questions(raw_questions);
        if self.questions.is_empty() {
            self.approval = true;
            let summary = request
                .get("summary")
                .and_then(Value::as_str)
                .unwrap_or("The agent asks for permission.");
            self.questions = vec![PromptQuestion {
                id: "decision".to_owned(),
                header: "Approve".to_owned(),
                question: summary.to_owned(),
                options: vec![
                    PromptOption {
                        label: "Approve".to_owned(),
                        description: String::new(),
                    },
                    PromptOption {
                        label: "Deny".to_owned(),
                        description: String::new(),
                    },
                ],
                multi_select: false,
            }];
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LaunchOutcome {
    pub thread_id: String,
    pub run_id: String,
    pub error: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CheckProgress {
    pub turn: Option<AgentTurn>,
    pub run: String,
    pub output: String,
    pub closed: bool,
}

#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors hand_off_task tool boolean arguments"
)]
#[derive(Debug, Clone, Default)]
pub struct HandOffInput {
    pub goal: String,
    pub folder: String,
    pub agent: String,
    pub casual: bool,
    pub runner: Option<String>,
    pub new_project: String,
    pub screenshot: bool,
    pub paths: Vec<String>,
    pub finder_selection: bool,
    pub draft: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HeadSnapshot {
    pub id: String,
    pub thinking: bool,
    pub prompts: Vec<IslandPromptItem>,
    pub can_leave_unread: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct RunningAgentJob {
    pub id: String,
    pub name: String,
    pub agent: String,
    pub step: String,
    pub latest_output: String,
    pub can_steer: bool,
    pub step_index: usize,
    pub total_steps: usize,
    pub progress: Option<f64>,
    pub started_at_epoch_ms: u64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CommandOutput {
    pub succeeded: bool,
    pub status: i32,
    pub stdout: String,
    pub stderr: String,
}

#[derive(Debug, Clone)]
pub struct ReplyInput {
    pub id: String,
    pub answers: BTreeMap<String, PromptAnswer>,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct AgentsLocation {
    pub executable: PathBuf,
    pub bin_script: PathBuf,
    pub is_electron: bool,
}

fn str_field(json: &Value, key: &str) -> String {
    json.get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned()
}
