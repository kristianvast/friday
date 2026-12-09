use std::sync::Arc;

use serde_json::{Value, json};

use crate::capture;
use crate::chronicle;
use crate::connections::ConnectedServices;
use crate::files;
use crate::guide;
use crate::home::FridayHome;
use crate::input_tools::{InputTools, ScreenTarget, is_direct_input_tool};
use crate::mcp::tools::recall_with_activity;
use crate::memory::Memory;
use crate::plugins::PluginManager;
use crate::proactive::{self, ProactiveService};
use crate::provider::Provider;
use crate::screen::ScreenToolHandler;

use super::tools::{ToolHandlerKind, ToolRegistry};

pub(super) struct DispatchInput<'a> {
    pub(super) tools: Option<&'a Arc<InputTools>>,
    pub(super) screen: Option<ScreenTarget>,
    pub(super) desktop: Option<&'a Arc<dyn ScreenToolHandler>>,
}

pub(super) async fn dispatch_tool(
    name: &str,
    args: &Value,
    memory: &Arc<Memory>,
    plugins: Option<&Arc<PluginManager>>,
    provider: Option<&Arc<Provider>>,
    services: Option<&Arc<ConnectedServices>>,
    input: DispatchInput<'_>,
) -> Value {
    if let Some(svc) = services
        && let Some(reply) = svc.dispatch_tool(name, args).await
    {
        return ToolRegistry::finished(reply);
    }
    if let Some(manager) = plugins {
        let manager = Arc::clone(manager);
        let tool = name.to_owned();
        let args_cloned = args.clone();
        if let Ok(Some(reply)) =
            tokio::task::spawn_blocking(move || manager.call_tool(&tool, &args_cloned, None)).await
        {
            return ToolRegistry::finished(reply);
        }
    }
    let raw = match name {
        "remember" => run_remember(memory, args),
        "recall" => run_recall(memory, args),
        "list_files" => {
            let path = str_arg(args, "path").to_owned();
            tokio::task::spawn_blocking(move || files::list_files(&path))
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
        }
        "read_file" => {
            let path = str_arg(args, "path").to_owned();
            let from_line = usize::try_from(int_arg(args, "from_line").max(0)).unwrap_or(0);
            tokio::task::spawn_blocking(move || files::read_file(&path, from_line))
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
        }
        "search_files" => {
            let path = str_arg(args, "path").to_owned();
            let query = str_arg(args, "query").to_owned();
            tokio::task::spawn_blocking(move || files::search_files(&path, &query))
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
        }
        "friday_guide" => guide::run(args),
        "web_search" => run_web_search(provider, str_arg(args, "query")).await,
        "read_snapshots" => run_with_home(memory, |home| {
            chronicle::read_snapshots(&home, str_arg(args, "ids"))
        }),
        "pause_capture" => run_with_home(memory, |home| capture::run_pause_capture(&home, args)),
        "report_issue" => match home_from_memory(memory) {
            Some(home) => {
                crate::issue::IssueReporter::for_home(&home)
                    .report(
                        str_arg(args, "title"),
                        str_arg(args, "description"),
                        str_arg(args, "labels"),
                    )
                    .await
            }
            None => json!({ "error": "Could not locate Friday home directory." }),
        },
        tool if is_direct_input_tool(tool) => match input.tools {
            Some(tools) => {
                let tools = Arc::clone(tools);
                let tool_name = tool.to_owned();
                let args_cloned = args.clone();
                let latest_screen = input.screen;
                tokio::task::spawn_blocking(move || {
                    tools.call(&tool_name, &args_cloned, latest_screen)
                })
                .await
                .unwrap_or_else(|err| json!({ "error": err.to_string() }))
            }
            None => json!({
                "error": format!("Tool '{tool}' is not available: no input backend is configured.")
            }),
        },
        tool if proactive::is_proactive_tool(tool) => run_with_home(memory, |home| {
            ProactiveService::open(home)
                .run_tool(tool, args, proactive::now_epoch())
                .unwrap_or_else(|| json!({ "error": format!("Unknown tool {tool}") }))
        }),
        other => match (ToolRegistry::lookup(other), input.desktop) {
            (Some(ToolHandlerKind::Implemented), Some(desktop)) if desktop.handles(other) => {
                desktop.call(other, args).await
            }
            (Some(ToolHandlerKind::Implemented), None) => json!({
                "error": format!("Tool '{other}' is not available: no desktop backend is configured.")
            }),
            (Some(ToolHandlerKind::Later(milestone)), _) => json!({
                "error": format!("Tool '{other}' is not available on this system yet (planned for {milestone}).")
            }),
            _ => json!({ "error": format!("Unknown tool {other}") }),
        },
    };
    ToolRegistry::finished(raw)
}

fn run_remember(memory: &Memory, args: &Value) -> Value {
    if !str_arg(args, "url").is_empty() {
        return json!({
            "error": "Saving links or files by URL in remember is not available on this system yet."
        });
    }
    let kind_raw = str_arg(args, "kind");
    let kind = if kind_raw.is_empty() {
        "fact"
    } else {
        kind_raw
    };
    let text = str_arg(args, "text");
    let title_raw = str_arg(args, "title");
    let title = (!title_raw.is_empty()).then_some(title_raw);
    let stored = memory.add(kind, text, title, true);
    json!({ "ok": true, "stored": stored })
}

fn run_recall(memory: &Memory, args: &Value) -> Value {
    let scope_raw = str_arg(args, "scope");
    let scope = if scope_raw.is_empty() {
        "all"
    } else {
        scope_raw
    };
    let days = int_arg(args, "days");
    let effective_days = if days > 0 { days } else { 30 };
    if let Some(home) = home_from_memory(memory) {
        return recall_with_activity(&home, memory, str_arg(args, "query"), scope, effective_days);
    }
    memory.recall(str_arg(args, "query"), scope)
}

fn home_from_memory(memory: &Memory) -> Option<FridayHome> {
    let parent = memory.root().parent()?;
    FridayHome::resolve_with(Some(&parent.to_string_lossy()), None).ok()
}

fn run_with_home(memory: &Memory, f: impl FnOnce(FridayHome) -> Value) -> Value {
    let Some(home) = home_from_memory(memory) else {
        return json!({ "error": "Could not locate Friday home directory." });
    };
    f(home)
}

async fn run_web_search(provider: Option<&Arc<Provider>>, query: &str) -> Value {
    let Some(provider) = provider else {
        return json!({ "error": "Web search needs your OpenAI API key in Account settings." });
    };
    let ctx = provider.dispatch_context();
    let snap = provider.snapshot();
    match crate::provider::backend_openai::web_search(&ctx.http, query, &snap).await {
        Ok(reply) => reply,
        Err(err) => json!({ "error": err.to_string() }),
    }
}

fn str_arg<'a>(args: &'a Value, key: &str) -> &'a str {
    args.get(key).and_then(Value::as_str).unwrap_or("")
}

fn int_arg(args: &Value, key: &str) -> i64 {
    args.get(key)
        .and_then(|v| {
            v.as_i64().or_else(|| {
                #[expect(
                    clippy::cast_possible_truncation,
                    reason = "JSON numeric line parameter converts to integer line number"
                )]
                v.as_f64().map(|f| f as i64)
            })
        })
        .unwrap_or(0)
}
