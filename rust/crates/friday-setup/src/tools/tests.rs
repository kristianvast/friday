use serde_json::{Value, json};

use super::{DeclarationOptions, declarations, writer};
use crate::platform::Platform;

fn tool_names(tools: &[Value]) -> Vec<&str> {
    tools
        .iter()
        .filter_map(|tool| tool.get("name").and_then(Value::as_str))
        .collect()
}

#[test]
fn voice_and_chat_sets_enforce_live_vs_chat_rules() {
    let voice = declarations(&DeclarationOptions::voice(Platform::Mac));
    let chat = declarations(&DeclarationOptions::chat(Platform::Mac));

    let voice_names = tool_names(&voice);
    let chat_names = tool_names(&chat);

    assert!(voice_names.contains(&"end_conversation"));
    assert!(voice_names.contains(&"ignore_audio"));
    assert!(voice_names.contains(&"ask_question"));
    assert!(voice_names.contains(&"type_text"));
    assert!(voice_names.contains(&"press_keys"));
    assert!(voice_names.contains(&"move_mouse"));
    assert!(voice_names.contains(&"click"));
    assert!(voice_names.contains(&"drag"));
    assert!(voice_names.contains(&"scroll"));
    assert!(voice_names.contains(&"friday_agents_tasks"));
    assert!(voice_names.contains(&"friday_agents_reply"));
    assert!(voice_names.contains(&"friday_agents_answer"));
    assert!(!voice_names.contains(&"run_shell"));

    assert!(chat_names.contains(&"type_text"));
    assert!(chat_names.contains(&"press_keys"));
    assert!(chat_names.contains(&"move_mouse"));
    assert!(chat_names.contains(&"click"));
    assert!(chat_names.contains(&"drag"));
    assert!(chat_names.contains(&"scroll"));
    assert!(chat_names.contains(&"run_shell"));
    assert!(!chat_names.contains(&"friday_agents_tasks"));
    assert!(!chat_names.contains(&"friday_agents_reply"));
    assert!(!chat_names.contains(&"friday_agents_answer"));
    assert!(!chat_names.contains(&"end_conversation"));
    assert!(!chat_names.contains(&"ignore_audio"));
    assert!(!chat_names.contains(&"ask_question"));

    for tool in &chat {
        assert!(tool.get("behavior").is_none());
    }
    for tool in &voice {
        let name = tool.get("name").and_then(Value::as_str);
        let expected = if name == Some("draw") {
            "NON_BLOCKING"
        } else {
            "BLOCKING"
        };
        assert_eq!(tool.get("behavior").and_then(Value::as_str), Some(expected));
    }
}

#[test]
fn optional_groups_and_narrated_plugins_toggle_cleanly() {
    let extra = [json!({"name": "animations_animate", "description": "animate"})];
    let options = DeclarationOptions {
        platform: Platform::Linux,
        live: true,
        agents_addon: false,
        omo_installed: false,
        extra_tools: &extra,
        narrated: &["animations_animate"],
    };
    let list = declarations(&options);
    let names = tool_names(&list);

    assert!(!names.contains(&"agent_list_sessions"));
    assert!(!names.contains(&"ask_question"));
    assert!(!names.contains(&"hand_off_task"));
    assert!(!names.contains(&"list_projects"));
    assert!(!names.contains(&"friday_agents_tasks"));
    assert!(names.contains(&"animations_animate"));

    let animate = list
        .iter()
        .find(|tool| tool.get("name").and_then(Value::as_str) == Some("animations_animate"));
    assert_eq!(
        animate
            .and_then(|t| t.get("behavior"))
            .and_then(Value::as_str),
        Some("NON_BLOCKING")
    );
}

#[test]
fn writer_subset_contains_only_recall_and_read_snapshots() {
    let list = writer(Platform::Mac);
    assert_eq!(tool_names(&list), vec!["recall", "read_snapshots"]);
}
