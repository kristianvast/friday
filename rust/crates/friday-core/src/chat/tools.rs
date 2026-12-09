use std::sync::Arc;
use std::time::Duration;

use friday_setup::platform::Platform;
use friday_setup::tools::{self, DeclarationOptions};
use serde_json::{Value, json};
use tokio::process::Command;

use crate::agent::{ToolHandlerKind, ToolRegistry};
use crate::capture;
use crate::connections::ConnectedServices;
use crate::files;
use crate::guide;
use crate::home::FridayHome;
use crate::input_tools::{InputTools, is_direct_input_tool};
use crate::log::Log;
use crate::mask::mask_secrets;
use crate::mcp::activity;
use crate::mcp::tools::recall_with_activity;
use crate::memory::{Memory, current_platform};
use crate::model::ToolFuture;
use crate::plugins::PluginManager;
use crate::proactive::{self, ProactiveService};
use crate::provider::Provider;
use crate::screen::SCREEN_TOOL_NAMES;

const SHELL_TIMEOUT: Duration = Duration::from_secs(30);
const CHAT_ONLY_UNAVAILABLE: &[&str] = &["report_friday_issue"];

pub fn describe_tool(name: &str, args: &Value) -> String {
    ToolRegistry::describe(name, args)
}

pub fn finish_tool_result(raw: Value) -> Value {
    ToolRegistry::finished(raw)
}

pub trait ChatToolRegistry: Send + Sync {
    fn declarations(&self) -> Vec<Value>;
    fn describe(&self, name: &str, args: &Value) -> String;
    fn run<'a>(&'a self, name: &'a str, args: Value) -> ToolFuture<'a>;
    fn note_user_turn(&self) {}
}

#[derive(Debug)]
pub struct DefaultChatTools {
    home: FridayHome,
    memory: Arc<Memory>,
    platform: Platform,
    plugins: Option<Arc<PluginManager>>,
    provider: Option<Arc<Provider>>,
    services: Option<Arc<ConnectedServices>>,
    input: Option<Arc<InputTools>>,
}

impl DefaultChatTools {
    pub fn new(
        home: FridayHome,
        memory: Arc<Memory>,
        plugins: Option<Arc<PluginManager>>,
        provider: Option<Arc<Provider>>,
    ) -> Self {
        Self::with_services(home, memory, plugins, provider, None)
    }

    pub fn with_services(
        home: FridayHome,
        memory: Arc<Memory>,
        plugins: Option<Arc<PluginManager>>,
        provider: Option<Arc<Provider>>,
        services: Option<Arc<ConnectedServices>>,
    ) -> Self {
        Self {
            home,
            memory,
            platform: current_platform(),
            plugins,
            provider,
            services,
            input: None,
        }
    }

    #[must_use]
    pub fn with_input(mut self, input: Arc<InputTools>) -> Self {
        self.input = Some(input);
        self
    }

    async fn dispatch(&self, name: &str, args: &Value) -> Value {
        let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("");
        if let Some(services) = &self.services
            && let Some(result) = services.dispatch_tool(name, args).await
        {
            return result;
        }
        if let Some(plugins) = &self.plugins
            && let Some(result) = plugins.call_tool(name, args, None)
        {
            return result;
        }
        match name {
            "list_files" => files::list_files(text("path")),
            "read_file" => {
                let from = args
                    .get("from_line")
                    .and_then(Value::as_u64)
                    .and_then(|n| usize::try_from(n).ok())
                    .unwrap_or(1);
                files::read_file(text("path"), from)
            }
            "search_files" => files::search_files(text("path"), text("query")),
            guide::NAME => guide::run(args),
            "web_search" => run_web_search(self.provider.as_ref(), text("query")).await,
            "remember" => self.run_remember(args),
            "recall" => {
                let scope = text("scope").trim();
                let days = args.get("days").and_then(Value::as_i64).unwrap_or(30);
                recall_with_activity(
                    &self.home,
                    &self.memory,
                    text("query"),
                    if scope.is_empty() { "all" } else { scope },
                    if days > 0 { days } else { 30 },
                )
            }
            "read_snapshots" => activity::read_snapshots(&self.home, text("ids")),
            "pause_capture" => capture::run_pause_capture(&self.home, args),
            tool if is_direct_input_tool(tool) => match &self.input {
                Some(tools) => {
                    let tools = Arc::clone(tools);
                    let tool_name = tool.to_owned();
                    let args_cloned = args.clone();
                    tokio::task::spawn_blocking(move || tools.call(&tool_name, &args_cloned, None))
                        .await
                        .unwrap_or_else(|err| json!({ "error": err.to_string() }))
                }
                None => json!({
                    "error": format!("Tool '{tool}' is not available: no input backend is configured.")
                }),
            },
            tool if proactive::is_proactive_tool(tool) => ProactiveService::open(self.home.clone())
                .run_tool(tool, args, proactive::now_epoch())
                .unwrap_or_else(|| json!({ "error": format!("Unknown tool {tool}") })),
            tool if SCREEN_TOOL_NAMES.contains(&tool) => json!({
                "error": format!("Tool '{tool}' is not available on this system yet.")
            }),
            "run_shell" => run_shell_command(text("command")).await,
            other => match ToolRegistry::lookup(other) {
                Some(ToolHandlerKind::Later(milestone)) => json!({
                    "error": format!(
                        "Tool '{other}' is not available on this system yet (planned for {milestone})."
                    )
                }),
                Some(ToolHandlerKind::Session) => json!({
                    "error": format!("Tool '{other}' is not available on this system yet.")
                }),
                _ if CHAT_ONLY_UNAVAILABLE.contains(&other) => json!({
                    "error": format!("Tool '{other}' is not available on this system yet.")
                }),
                _ => json!({ "error": format!("Unknown tool {other}") }),
            },
        }
    }

    fn run_remember(&self, args: &Value) -> Value {
        let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("");
        if !text("url").trim().is_empty() {
            return json!({
                "error": "Saving web links is not available on this system yet."
            });
        }
        let kind = text("kind").trim();
        let title = text("title").trim();
        let source = text("source").trim();
        let collection = text("collection").trim();
        let effective_kind = if kind.is_empty() {
            if source.is_empty() && collection.is_empty() {
                "fact"
            } else {
                "saved"
            }
        } else {
            kind
        };
        let added = self.memory.add(
            effective_kind,
            text("text"),
            (!title.is_empty()).then_some(title),
            true,
        );
        json!({ "ok": true, "stored": added })
    }
}

impl ChatToolRegistry for DefaultChatTools {
    fn declarations(&self) -> Vec<Value> {
        let extra = self
            .plugins
            .as_ref()
            .map(|p| p.declarations(false))
            .unwrap_or_default();
        let mut opts = DeclarationOptions::chat(self.platform);
        opts.extra_tools = &extra;
        tools::declarations(&opts)
    }

    fn describe(&self, name: &str, args: &Value) -> String {
        ToolRegistry::describe(name, args)
    }

    fn run<'a>(&'a self, name: &'a str, args: Value) -> ToolFuture<'a> {
        Box::pin(async move {
            Log::write(&format!(
                "chat tool: {name} {}",
                serde_json::to_string(&args).unwrap_or_default()
            ));
            ToolRegistry::finished(self.dispatch(name, &args).await)
        })
    }

    fn note_user_turn(&self) {
        if let Some(services) = &self.services {
            services.note_user_turn();
        }
    }
}

async fn run_web_search(provider: Option<&Arc<Provider>>, query: &str) -> Value {
    let Some(provider) = provider else {
        return json!({ "error": "Web search is not available without a configured provider." });
    };
    let ctx = provider.dispatch_context();
    let snap = provider.snapshot();
    match crate::provider::backend_openai::web_search(&ctx.http, query, &snap).await {
        Ok(reply) => reply,
        Err(err) => json!({ "error": err.to_string() }),
    }
}

async fn run_shell_command(command: &str) -> Value {
    let trimmed = command.trim();
    if trimmed.is_empty() {
        return json!({ "error": "Command cannot be empty." });
    }
    let mut cmd = if cfg!(windows) {
        let mut c = Command::new("cmd");
        c.args(["/C", trimmed]);
        c
    } else {
        let mut c = Command::new("sh");
        c.args(["-c", trimmed]);
        c
    };
    cmd.kill_on_drop(true);
    let output = match tokio::time::timeout(SHELL_TIMEOUT, cmd.output()).await {
        Ok(Ok(out)) => out,
        Ok(Err(err)) => return json!({ "error": format!("Shell command failed: {err}") }),
        Err(_) => return json!({ "error": "Shell command timed out after 30 seconds." }),
    };
    let stdout = mask_secrets(&String::from_utf8_lossy(&output.stdout));
    let stderr = mask_secrets(&String::from_utf8_lossy(&output.stderr));
    let code = output.status.code().unwrap_or(-1);
    json!({
        "exit_code": code,
        "stdout": stdout,
        "stderr": stderr,
    })
}
