use std::collections::BTreeSet;
use std::path::Path;

use serde_json::{Map, Value, json};

use crate::voice::ToolResponse;

pub const RESULT_LIMIT: usize = 20_000;
pub const NO_SCREEN: &str = "No screenshot was sent: Friday cannot capture the screen because Screen Recording is not available. Do not guess what is on screen; tell the user you cannot see it.";
const REFUSAL_MESSAGE: &str = "Narration is in progress. Do not call tools; just finish speaking.";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ToolHandlerKind {
    Session,
    Implemented,
    Later(&'static str),
}

const REGISTRY: &[(&str, ToolHandlerKind)] = &[
    ("end_conversation", ToolHandlerKind::Session),
    ("ignore_audio", ToolHandlerKind::Session),
    ("look_at_screen", ToolHandlerKind::Session),
    ("remember", ToolHandlerKind::Implemented),
    ("recall", ToolHandlerKind::Implemented),
    ("list_files", ToolHandlerKind::Implemented),
    ("read_file", ToolHandlerKind::Implemented),
    ("search_files", ToolHandlerKind::Implemented),
    ("friday_guide", ToolHandlerKind::Implemented),
    ("web_search", ToolHandlerKind::Implemented),
    ("list_open", ToolHandlerKind::Implemented),
    ("open_app", ToolHandlerKind::Implemented),
    ("list_tabs", ToolHandlerKind::Implemented),
    ("switch_tab", ToolHandlerKind::Implemented),
    ("open_url", ToolHandlerKind::Implemented),
    ("show_screen", ToolHandlerKind::Implemented),
    ("draw", ToolHandlerKind::Later("M5 Screen & Lessons")),
    (
        "replay_lesson",
        ToolHandlerKind::Later("M5 Screen & Lessons"),
    ),
    ("read_field", ToolHandlerKind::Later("M6 Writer")),
    ("write_text", ToolHandlerKind::Later("M6 Writer")),
    ("read_snapshots", ToolHandlerKind::Implemented),
    ("pause_capture", ToolHandlerKind::Implemented),
    ("report_issue", ToolHandlerKind::Implemented),
    ("set_reminder", ToolHandlerKind::Implemented),
    ("list_reminders", ToolHandlerKind::Implemented),
    ("cancel_reminder", ToolHandlerKind::Implemented),
    ("nudge_history", ToolHandlerKind::Implemented),
    ("set_briefs", ToolHandlerKind::Implemented),
    ("calendar_event", ToolHandlerKind::Implemented),
    ("calendar_day", ToolHandlerKind::Implemented),
    ("calendar_find", ToolHandlerKind::Implemented),
    ("calendar_change", ToolHandlerKind::Implemented),
    ("calendar_delete", ToolHandlerKind::Implemented),
    ("calendar_connect", ToolHandlerKind::Implemented),
    ("mail_find", ToolHandlerKind::Later("Gmail")),
    ("mail_read", ToolHandlerKind::Later("Gmail")),
    ("mail_draft", ToolHandlerKind::Later("Gmail")),
    ("github_inbox", ToolHandlerKind::Implemented),
    ("github_my_work", ToolHandlerKind::Implemented),
    ("github_search", ToolHandlerKind::Implemented),
    ("github_read", ToolHandlerKind::Implemented),
    ("github_comment", ToolHandlerKind::Implemented),
    ("github_connect", ToolHandlerKind::Implemented),
    ("list_projects", ToolHandlerKind::Implemented),
    ("hand_off_task", ToolHandlerKind::Implemented),
    ("list_agent_threads", ToolHandlerKind::Implemented),
    ("open_agent_thread", ToolHandlerKind::Implemented),
    ("friday_agents_tasks", ToolHandlerKind::Implemented),
    ("friday_agents_reply", ToolHandlerKind::Implemented),
    ("friday_agents_answer", ToolHandlerKind::Implemented),
    ("ask_question", ToolHandlerKind::Implemented),
    ("agent_list_sessions", ToolHandlerKind::Implemented),
    ("agent_read_context", ToolHandlerKind::Implemented),
    ("agent_send_prompt", ToolHandlerKind::Implemented),
    ("agent_stop", ToolHandlerKind::Implemented),
    ("agent_answer_question", ToolHandlerKind::Implemented),
    ("move_mouse", ToolHandlerKind::Implemented),
    ("click", ToolHandlerKind::Implemented),
    ("drag", ToolHandlerKind::Implemented),
    ("scroll", ToolHandlerKind::Implemented),
    ("type_text", ToolHandlerKind::Implemented),
    ("press_keys", ToolHandlerKind::Implemented),
];

#[derive(Debug, Default, Clone, Copy)]
pub struct ToolRegistry;

impl ToolRegistry {
    pub const fn entries() -> &'static [(&'static str, ToolHandlerKind)] {
        REGISTRY
    }

    pub fn lookup(name: &str) -> Option<ToolHandlerKind> {
        REGISTRY
            .iter()
            .find_map(|(entry, kind)| (*entry == name).then_some(*kind))
    }

    pub fn describe(name: &str, args: &Value) -> String {
        let field = |key: &str| -> String {
            args.get(key)
                .and_then(Value::as_str)
                .unwrap_or("")
                .chars()
                .take(40)
                .collect()
        };
        match name {
            "open_app" => format!("Opening {}", field("name")),
            "open_url" => format!("Opening {}", field("url")),
            "calendar_event" => "Booking an event".to_owned(),
            "calendar_day" => "Opening a calendar day".to_owned(),
            "calendar_find" => "Checking your calendar".to_owned(),
            "calendar_change" => "Changing an event".to_owned(),
            "calendar_delete" => "Deleting an event".to_owned(),
            "calendar_connect" => "Connecting Google Calendar".to_owned(),
            "mail_find" => "Searching your mail".to_owned(),
            "mail_read" => "Reading an email".to_owned(),
            "mail_draft" => "Writing a draft".to_owned(),
            "github_inbox" => "Checking GitHub notifications".to_owned(),
            "github_my_work" => "Checking your GitHub work".to_owned(),
            "github_search" => "Searching GitHub".to_owned(),
            "github_read" => format!("Reading {}", field("ref")),
            "github_comment" => "Commenting on GitHub".to_owned(),
            "github_connect" => "Connecting GitHub".to_owned(),
            "move_mouse" => "Moving the pointer".to_owned(),
            "click" => "Clicking".to_owned(),
            "drag" => "Dragging".to_owned(),
            "scroll" => "Scrolling".to_owned(),
            "type_text" => "Typing".to_owned(),
            "press_keys" => format!("Pressing {}", field("keys")),
            "list_open" => "Checking what is open".to_owned(),
            "list_tabs" => "Checking your tabs".to_owned(),
            "switch_tab" => "Switching tab".to_owned(),
            "show_screen" => "Looking at another screen".to_owned(),
            "look_at_screen" => "Looking at the screen".to_owned(),
            "ignore_audio" => "Ignoring background sound".to_owned(),
            "run_shell" => "Running a command".to_owned(),
            "draw" => "Drawing on your screen".to_owned(),
            "web_search" => "Searching the web".to_owned(),
            "list_files" => format!("Looking through {}", field("path")),
            "read_file" => {
                let path = field("path");
                let leaf = Path::new(&path)
                    .file_name()
                    .map_or(path.as_str(), |n| n.to_str().unwrap_or(path.as_str()));
                format!("Reading {leaf}")
            }
            "search_files" => format!("Searching for {}", field("query")),
            "read_field" => "Reading the field".to_owned(),
            "write_text" => "Writing".to_owned(),
            "replay_lesson" => "Replaying a lesson".to_owned(),
            "remember" => "Saving to memory".to_owned(),
            "recall" => "Checking memory".to_owned(),
            "read_snapshots" => "Reading saved screen text".to_owned(),
            "pause_capture" => "Updating capture".to_owned(),
            "friday_guide" => "Checking Friday's guide".to_owned(),
            "set_reminder" => "Setting a reminder".to_owned(),
            "list_reminders" | "nudge_history" => "Checking reminders".to_owned(),
            "cancel_reminder" => "Cancelling a reminder".to_owned(),
            "set_briefs" => "Updating your briefs".to_owned(),
            "ask_question" => "Asking you a question".to_owned(),
            "agent_list_sessions" => "Checking open coding agents".to_owned(),
            "agent_read_context" => "Reading agent context".to_owned(),
            "agent_send_prompt" => "Prompting your agent".to_owned(),
            "agent_stop" => "Stopping your agent".to_owned(),
            "agent_answer_question" | "friday_agents_answer" => "Answering your agent".to_owned(),
            "hand_off_task" => "Handing it off".to_owned(),
            "list_projects" => "Checking your projects".to_owned(),
            "list_agent_threads" => "Checking your agent threads".to_owned(),
            "open_agent_thread" => "Opening the thread".to_owned(),
            "friday_agents_tasks" => "Checking your handed-off jobs".to_owned(),
            "friday_agents_reply" => "Sending follow-up to agent".to_owned(),
            "report_issue" => "Opening a GitHub issue".to_owned(),
            other => other.to_owned(),
        }
    }

    pub fn finished(raw: Value) -> Value {
        let mut map = match raw {
            Value::Object(map) => map,
            _ => Map::new(),
        };
        let has_error = map.get("error").is_some_and(|v| !v.is_null());
        let status = if has_error { "error" } else { "ok" };
        let message = map
            .get("error")
            .filter(|v| !v.is_null())
            .or_else(|| map.get("note").filter(|v| !v.is_null()))
            .cloned();
        map.insert("status".to_owned(), Value::String(status.to_owned()));
        if let Some(msg) = message {
            map.insert("message".to_owned(), msg);
        }
        for key in ["ok", "error", "note"] {
            map.remove(key);
        }
        let result = Value::Object(map);
        let serialized = result.to_string();
        if serialized.len() > RESULT_LIMIT {
            let total = serialized.chars().count();
            let prefix: String = serialized.chars().take(RESULT_LIMIT).collect();
            return json!({
                "status": "ok",
                "result_start": prefix,
                "message": format!(
                    "Cut to the first {RESULT_LIMIT} of {total} characters. Ask the tool for something narrower if you need more."
                ),
            });
        }
        result
    }
}

pub fn without_screen(responses: &mut [ToolResponse]) {
    let Some(last) = responses.last_mut() else {
        return;
    };
    let is_look = last.get("name").and_then(Value::as_str) == Some("look_at_screen");
    if let Some(Value::Object(response)) = last.get_mut("response") {
        response.insert("screen".to_owned(), Value::String(NO_SCREEN.to_owned()));
        if is_look {
            response.insert("status".to_owned(), Value::String("error".to_owned()));
        }
    }
}

pub fn refusal(
    name: &str,
    drawing: bool,
    narrated_plugins: &BTreeSet<String>,
) -> Option<&'static str> {
    if drawing
        && (matches!(name, "look_at_screen" | "list_open" | "show_screen")
            || narrated_plugins.contains(name))
    {
        return Some(REFUSAL_MESSAGE);
    }
    None
}

pub fn refusal_selftest() -> bool {
    let empty = BTreeSet::new();
    let looking = ["look_at_screen", "draw"]
        .into_iter()
        .all(|name| refusal(name, false, &empty).is_none());
    let narrating = ["look_at_screen", "list_open", "show_screen"]
        .into_iter()
        .all(|name| refusal(name, true, &empty).is_some())
        && ["draw", "end_conversation"]
            .into_iter()
            .all(|name| refusal(name, true, &empty).is_none());
    let mut with_plugin = BTreeSet::new();
    with_plugin.insert("animations_animate".to_owned());
    let plugin_blocked = refusal("animations_animate", true, &with_plugin).is_some()
        && refusal("animations_animate", false, &with_plugin).is_none();
    println!(
        "hands off: tools allowed outside narration {looking}, stray tools blocked while narrating {narrating}, narrated plugin blocked {plugin_blocked}"
    );
    looking && narrating && plugin_blocked
}
