use std::collections::BTreeSet;
use std::sync::Arc;
use std::time::Duration;

use friday_setup::tools::SHOWS_SCREEN;
use serde_json::{Map, Value, json};
use tokio::sync::{Notify, mpsc};
use tokio::time::Instant;

use crate::connections::ConnectedServices;
use crate::input_tools::InputTools;
use crate::log::Log;
use crate::memory::Memory;
use crate::plugins::PluginManager;
use crate::provider::Provider;
use crate::screen::ScreenToolHandler;
use crate::voice::{ToolCall, ToolResponse, VoiceInput};

use super::actor::AgentActor;
use super::ports::{AudioDevice, ScreenCapture};
use super::tool_dispatch::{DispatchInput, dispatch_tool};
use super::tools::{ToolRegistry, refusal, without_screen};
use super::types::{AgentPhase, NOISE_LIMIT};

pub(super) struct ToolBatchOutcome {
    pub(super) generation: u64,
    pub(super) responses: Vec<ToolResponse>,
    pub(super) screenshot: Option<Vec<u8>>,
    pub(super) frames_captured: usize,
    pub(super) elapsed: Duration,
    pub(super) end_requested: bool,
    pub(super) noise_hits: u32,
    pub(super) all_ignore_audio: bool,
    pub(super) web_search_queries: Vec<String>,
}

struct ToolBatchContext {
    generation: u64,
    drawing: bool,
    narrated: BTreeSet<String>,
    memory: Arc<Memory>,
    plugins: Option<Arc<PluginManager>>,
    provider: Option<Arc<Provider>>,
    services: Option<Arc<ConnectedServices>>,
    input: Option<Arc<InputTools>>,
    desktop: Option<Arc<dyn ScreenToolHandler>>,
    screen: Arc<dyn ScreenCapture>,
    audio: Arc<dyn AudioDevice>,
    playback_notify: Arc<Notify>,
    headless: bool,
    action_tx: mpsc::Sender<(u64, String)>,
}

impl ToolBatchContext {
    fn dispatch_input(&self) -> DispatchInput<'_> {
        DispatchInput {
            tools: self.input.as_ref(),
            screen: self.screen.latest_screen(),
            desktop: self.desktop.as_ref(),
        }
    }
}

impl AgentActor {
    pub(super) fn cancel_tools(&mut self) {
        if let Some(handle) = self.rt.tool_work.take() {
            handle.abort();
        }
        self.rt.tool_generation = self.rt.tool_generation.saturating_add(1);
        self.state.action_text.clear();
        self.state.phase = AgentPhase::Listening;
        self.publish_state();
    }

    pub(super) fn run_tools(&mut self, calls: Vec<ToolCall>) {
        let narrated = self.narrated_plugins();
        let supports_deferred = self
            .session
            .as_ref()
            .is_none_or(|s| s.supports_deferred_tool_reply());
        let mut blocking_calls = Vec::new();
        for call in calls {
            let id = call_str(&call, "id").to_owned();
            let name = call_str(&call, "name").to_owned();
            let args = call.get("args").cloned().unwrap_or_else(|| json!({}));
            self.rt.tools_run.push(name.clone());
            let description = ToolRegistry::describe(&name, &args);
            self.rt.actions.push(description.clone());
            Log::write(&format!("tool: {name} {args}"));
            if supports_deferred && narrated.contains(&name) {
                self.state.phase = AgentPhase::Acting;
                self.state.action_text = description;
                self.publish_state();
                self.plugin_aloud(name, id, args);
                continue;
            }
            blocking_calls.push((id, name, args, description));
        }
        if blocking_calls.is_empty() {
            return;
        }
        if let Some(prev) = self.rt.tool_work.take() {
            prev.abort();
        }
        self.rt.tool_generation = self.rt.tool_generation.saturating_add(1);
        let ctx = ToolBatchContext {
            generation: self.rt.tool_generation,
            drawing: self.rt.visual_narration.active(),
            narrated,
            memory: Arc::clone(&self.deps.memory),
            plugins: self.deps.plugins.clone(),
            provider: self.deps.provider.clone(),
            services: self.deps.services.clone(),
            input: self.deps.input.clone(),
            desktop: self.deps.desktop.clone(),
            screen: Arc::clone(&self.deps.screen),
            audio: Arc::clone(&self.deps.audio),
            playback_notify: Arc::clone(&self.playback_notify),
            headless: self.config.headless,
            action_tx: self.ch.action_tx.clone(),
        };
        let result_tx = self.ch.tool_result_tx.clone();
        let task = tokio::spawn(async move {
            let outcome = execute_tool_batch(ctx, blocking_calls).await;
            let _sent = result_tx.send(outcome).await;
        });
        self.rt.tool_work = Some(task.abort_handle());
    }

    pub(super) async fn finish_tool_batch(&mut self, outcome: ToolBatchOutcome) {
        if outcome.generation != self.rt.tool_generation {
            return;
        }
        self.rt.tool_work = None;
        self.rt.tool_time += outcome.elapsed;
        self.rt.frames_sent = self.rt.frames_sent.saturating_add(outcome.frames_captured);
        self.rt
            .web_search_queries
            .extend(outcome.web_search_queries);
        if outcome.end_requested {
            self.rt.end_requested = true;
        }
        self.rt.noise_turns = self.rt.noise_turns.saturating_add(outcome.noise_hits);
        if self.rt.noise_turns >= NOISE_LIMIT {
            self.end("only background noise").await;
            return;
        }
        self.last_activity_at = Instant::now();
        self.state.action_text.clear();
        self.state.phase = if outcome.all_ignore_audio {
            AgentPhase::Listening
        } else {
            AgentPhase::Thinking
        };
        self.publish_state();
        if !outcome.responses.is_empty() {
            self.send_session(VoiceInput::ToolResponses {
                responses: outcome.responses,
                screenshot: outcome.screenshot,
            });
        }
    }
}

async fn execute_tool_batch(
    ctx: ToolBatchContext,
    calls: Vec<(String, String, Value, String)>,
) -> ToolBatchOutcome {
    let mut responses = Vec::with_capacity(calls.len());
    let mut shows_screen = false;
    let mut elapsed = Duration::ZERO;
    let mut end_requested = false;
    let mut noise_hits = 0u32;
    let mut web_search_queries = Vec::new();
    let all_ignore_audio = calls.iter().all(|(_, name, _, _)| name == "ignore_audio");

    for (id, name, args, description) in calls {
        let _sent = ctx.action_tx.send((ctx.generation, description)).await;
        if name == "web_search"
            && let Some(query) = args.get("query").and_then(Value::as_str)
        {
            web_search_queries.push(query.to_owned());
        }
        let started = Instant::now();
        let (result, silent) = if let Some(msg) = refusal(&name, ctx.drawing, &ctx.narrated) {
            (json!({ "status": "error", "message": msg }), true)
        } else {
            match name.as_str() {
                "end_conversation" => {
                    end_requested = true;
                    (json!({ "status": "ok" }), false)
                }
                "look_at_screen" => {
                    shows_screen = true;
                    (json!({ "status": "ok" }), false)
                }
                "ignore_audio" => {
                    noise_hits = noise_hits.saturating_add(1);
                    (
                        json!({ "status": "ok", "message": "Say nothing and keep listening." }),
                        false,
                    )
                }
                _ => {
                    let res = dispatch_tool(
                        &name,
                        &args,
                        &ctx.memory,
                        ctx.plugins.as_ref(),
                        ctx.provider.as_ref(),
                        ctx.services.as_ref(),
                        ctx.dispatch_input(),
                    )
                    .await;
                    if SHOWS_SCREEN.contains(&name.as_str()) {
                        shows_screen = true;
                    }
                    (res, false)
                }
            }
        };
        let step_elapsed = Instant::now().saturating_duration_since(started);
        elapsed += step_elapsed;
        let snippet: String = result.to_string().chars().take(300).collect();
        Log::write(&format!(
            "tool result ({} ms): {snippet}",
            step_elapsed.as_millis()
        ));
        let mut response = Map::new();
        response.insert("id".to_owned(), json!(id));
        response.insert("name".to_owned(), json!(name));
        response.insert("response".to_owned(), result);
        if silent {
            response.insert("scheduling".to_owned(), json!("SILENT"));
        }
        responses.push(response);
    }

    let mut frames_captured = 0usize;
    let screenshot = if shows_screen {
        let captured = ctx.screen.capture(1920, 0.75).await;
        if captured.is_some() {
            frames_captured = 1;
            if !ctx.headless && ctx.audio.is_playing() {
                let notified = ctx.playback_notify.notified();
                if ctx.audio.is_playing() {
                    notified.await;
                }
            }
        } else {
            without_screen(&mut responses);
        }
        captured
    } else {
        None
    };

    ToolBatchOutcome {
        generation: ctx.generation,
        responses,
        screenshot,
        frames_captured,
        elapsed,
        end_requested,
        noise_hits,
        all_ignore_audio,
        web_search_queries,
    }
}

fn call_str<'a>(call: &'a ToolCall, key: &str) -> &'a str {
    call.get(key).and_then(Value::as_str).unwrap_or("")
}
