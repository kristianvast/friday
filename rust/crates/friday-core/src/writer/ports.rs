use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

use friday_setup::config::WRITER_MODEL;
use friday_setup::prompts;
use friday_setup::tools;
use serde_json::{Value, json};

use crate::home::FridayHome;
use crate::mcp::{activity, tools::recall_with_activity};
use crate::memory::{Memory, current_platform};
use crate::model::{StructuredRequest, ToolExecutor, ToolFuture, Vertex};
use crate::settings::Settings;

use super::types::WriterError;

pub const WRITER_TIMEOUT: Duration = Duration::from_secs(8);
pub const WRITER_TOOL_NAMES: &[&str] = &["read_field", "write_text"];

pub type WriterFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

#[derive(Debug, Clone)]
pub struct WriterModelInput {
    pub instruction: String,
    pub prompt: String,
    pub images: Vec<Vec<u8>>,
}

pub trait WriterModel: Send + Sync + fmt::Debug {
    fn generate(&self, input: WriterModelInput) -> WriterFuture<'_, Result<Value, WriterError>>;
}

struct WriterToolExecutor {
    home: FridayHome,
    memory: Arc<Memory>,
}

impl ToolExecutor for WriterToolExecutor {
    fn run<'a>(&'a self, name: &'a str, args: Value) -> ToolFuture<'a> {
        let name = name.to_owned();
        Box::pin(async move {
            let str_arg = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("");
            match name.as_str() {
                "recall" => {
                    let scope = str_arg("scope").trim();
                    let days = args.get("days").and_then(Value::as_i64).unwrap_or(30);
                    recall_with_activity(
                        &self.home,
                        &self.memory,
                        str_arg("query"),
                        if scope.is_empty() { "all" } else { scope },
                        if days > 0 { days } else { 30 },
                    )
                }
                "read_snapshots" => activity::read_snapshots(&self.home, str_arg("ids")),
                other => json!({ "error": format!("Unknown tool {other}") }),
            }
        })
    }
}

#[derive(Debug, Clone)]
pub struct VertexWriterModel {
    vertex: Vertex,
    home: FridayHome,
    memory: Arc<Memory>,
    tools: Vec<Value>,
    model: String,
    timeout: Duration,
}

impl VertexWriterModel {
    pub fn new(vertex: Vertex, home: FridayHome, memory: Arc<Memory>) -> Self {
        Self {
            vertex,
            home,
            memory,
            tools: tools::writer(current_platform()),
            model: WRITER_MODEL.to_owned(),
            timeout: WRITER_TIMEOUT,
        }
    }

    #[must_use]
    pub fn with_timeout(mut self, timeout: Duration) -> Self {
        self.timeout = timeout;
        self
    }

    pub fn instruction_from_settings(settings: &Settings) -> String {
        prompts::writer(&settings.writer_edit_rules(), &settings.writer_tap_rules())
    }
}

impl WriterModel for VertexWriterModel {
    fn generate(&self, input: WriterModelInput) -> WriterFuture<'_, Result<Value, WriterError>> {
        Box::pin(async move {
            let image_slices: Vec<&[u8]> = input.images.iter().map(Vec::as_slice).collect();
            let mut req = StructuredRequest::new(&self.model, &input.instruction, &input.prompt);
            req.images = &image_slices;
            req.tools = &self.tools;
            req.timeout = self.timeout;
            let executor = WriterToolExecutor {
                home: self.home.clone(),
                memory: Arc::clone(&self.memory),
            };
            self.vertex
                .structured(&req, &executor)
                .await
                .map_err(|err| WriterError::Model(err.to_string()))
        })
    }
}

pub trait WindowContextProvider: Send + Sync + fmt::Debug {
    fn front_window_text(&self) -> Option<String> {
        None
    }

    fn capture_screen_jpeg(&self) -> WriterFuture<'_, Option<Vec<u8>>> {
        Box::pin(async { None })
    }
}

#[derive(Debug, Default)]
pub struct NullWindowContext;

impl WindowContextProvider for NullWindowContext {}

pub trait DictationTranscriber: Send + Sync + fmt::Debug {
    fn transcribe_pcm_16k<'a>(
        &'a self,
        samples: &'a [f32],
    ) -> WriterFuture<'a, Result<String, WriterError>>;
}

#[derive(Debug, Default)]
pub struct NullDictationTranscriber;

impl DictationTranscriber for NullDictationTranscriber {
    fn transcribe_pcm_16k<'a>(
        &'a self,
        _samples: &'a [f32],
    ) -> WriterFuture<'a, Result<String, WriterError>> {
        Box::pin(async {
            Err(WriterError::Speech(
                "Local speech dictation is not configured.".to_owned(),
            ))
        })
    }
}

pub trait WriterToolHandler: Send + Sync + fmt::Debug {
    fn handles(&self, name: &str) -> bool {
        WRITER_TOOL_NAMES.contains(&name)
    }

    fn call<'a>(&'a self, name: &'a str, args: &'a Value) -> WriterFuture<'a, Value>;
}
