use std::collections::BTreeMap;
use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::time::Duration;

use serde_json::Value;

use super::types::{CommandOutput, HeadSnapshot, RunningAgentJob};

pub type SubagentFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

pub trait CommandRunner: Send + Sync + fmt::Debug {
    fn run<'a>(
        &'a self,
        program: &'a str,
        args: &'a [String],
        env: &'a BTreeMap<String, String>,
        timeout: Duration,
    ) -> SubagentFuture<'a, CommandOutput>;

    fn spawn_detached(
        &self,
        program: &str,
        args: &[String],
        env: &BTreeMap<String, String>,
    ) -> bool;
}

pub trait SubagentSummarizer: Send + Sync + fmt::Debug {
    fn summarize<'a>(&'a self, prompt: &'a str) -> SubagentFuture<'a, Option<String>>;
}

pub trait ConsentPrompter: Send + Sync + fmt::Debug {
    fn ask<'a>(&'a self, question: &'a str, note: &'a str) -> SubagentFuture<'a, bool>;
}

pub trait PluginTurnRunner: Send + Sync + fmt::Debug {
    fn turn(&self, runner: &str, arguments: &[String], folder: &str) -> Value;
}

pub trait HeadObserver: Send + Sync + fmt::Debug {
    fn on_heads_changed(&self, heads: Vec<HeadSnapshot>, running: Vec<RunningAgentJob>);
    fn on_problem(&self, message: &str);
}

pub trait ScreenshotCapturer: Send + Sync + fmt::Debug {
    fn capture_jpeg(&self) -> SubagentFuture<'_, Result<Vec<u8>, String>>;
}

impl ScreenshotCapturer for crate::screen::ScreenService {
    fn capture_jpeg(&self) -> SubagentFuture<'_, Result<Vec<u8>, String>> {
        Box::pin(async move {
            crate::agent::ScreenCapture::capture(self, 1920, 0.8)
                .await
                .ok_or_else(|| "screen capture unavailable".to_owned())
        })
    }
}
