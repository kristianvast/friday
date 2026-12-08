use std::collections::BTreeSet;
use std::sync::{Arc, PoisonError};

use serde_json::{Value, json};

use super::clock::Clock;
use super::lifecycle::LoadedPlugin;
use super::services::{HostServices, SpeakerFn};

pub(super) fn declarations(loaded: &[Arc<LoadedPlugin>], live: bool) -> Vec<Value> {
    loaded
        .iter()
        .flat_map(|plugin| {
            plugin.tools.iter().filter(move |tool| {
                let name = tool.get("name").and_then(Value::as_str).unwrap_or("");
                live || !plugin.voice_only.contains(name)
            })
        })
        .cloned()
        .collect()
}

pub(super) fn instruction_block(loaded: &[Arc<LoadedPlugin>]) -> String {
    let lines: Vec<String> = loaded
        .iter()
        .filter(|p| !p.instructions.is_empty())
        .map(|p| format!("- {}: {}", p.name, p.instructions))
        .collect();
    if lines.is_empty() {
        String::new()
    } else {
        format!("Extensions:\n{}", lines.join("\n"))
    }
}

pub(super) fn narrated(loaded: &[Arc<LoadedPlugin>]) -> BTreeSet<String> {
    let mut out = BTreeSet::new();
    for plugin in loaded {
        out.extend(plugin.narrated.iter().cloned());
    }
    out
}

pub(super) fn call_tool(
    loaded: &[Arc<LoadedPlugin>],
    tool_name: &str,
    arguments: &Value,
    speaker: Option<SpeakerFn>,
) -> Option<Value> {
    let plugin = loaded.iter().find(|p| p.tool_names.contains(tool_name))?;
    let spoken = speaker.is_some();
    if let Some(cb) = speaker {
        *plugin
            .speaker
            .write()
            .unwrap_or_else(PoisonError::into_inner) = Some(cb);
    }
    let reply = plugin.library.call(&json!({
        "op": "call",
        "tool": tool_name,
        "arguments": arguments,
        "spoken": spoken,
    }));
    if spoken {
        *plugin
            .speaker
            .write()
            .unwrap_or_else(PoisonError::into_inner) = None;
    }
    Some(reply)
}

pub(super) fn turn(
    loaded: &[Arc<LoadedPlugin>],
    runner: &str,
    arguments: &[String],
    folder: &str,
) -> Value {
    let Some(plugin) = loaded.iter().find(|p| p.id == runner) else {
        return json!({
            "error": format!("The extension {runner} that ran this hand-off is not installed.")
        });
    };
    plugin.library.call(&json!({
        "op": "turn",
        "arguments": arguments,
        "folder": folder,
    }))
}

pub(super) fn stop(loaded: &[Arc<LoadedPlugin>], services: &Arc<dyn HostServices>, reason: &str) {
    let users: Vec<&Arc<LoadedPlugin>> = loaded.iter().filter(|p| !p.uses.is_empty()).collect();
    if users.is_empty() {
        return;
    }
    services.cancel_generate();
    for plugin in users {
        let _reply = plugin
            .library
            .call(&json!({ "op": "stop", "reason": reason }));
    }
}

pub(super) fn notify_event(loaded: &[Arc<LoadedPlugin>], name: &str, payload: &Value) {
    for plugin in loaded {
        let _reply = plugin.library.call(&json!({
            "op": "event",
            "name": name,
            "payload": payload,
        }));
    }
}

pub(super) fn tick_due(
    loaded_before: &[Arc<LoadedPlugin>],
    current_loaded: impl Fn() -> Vec<Arc<LoadedPlugin>>,
    clock: &dyn Clock,
    services: &Arc<dyn HostServices>,
) -> Vec<String> {
    let now = clock.now();
    let mut delivered = Vec::new();
    for plugin in loaded_before {
        let due = {
            let mut tracker = plugin.tick.lock().unwrap_or_else(PoisonError::into_inner);
            if let Some(t) = tracker.as_mut()
                && t.is_due(now)
            {
                t.mark_ticked(now);
                true
            } else {
                false
            }
        };
        if !due {
            continue;
        }
        let reply = plugin.library.call(&json!({ "op": "tick" }));
        let still_loaded = current_loaded().iter().any(|p| p.lease == plugin.lease);
        if still_loaded
            && let Some(note) = reply.get("note").and_then(Value::as_str)
            && !note.is_empty()
        {
            services.deliver_note(note);
            delivered.push(note.to_owned());
        }
    }
    delivered
}
