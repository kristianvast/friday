#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

mod agent_common;

use std::collections::BTreeSet;
use std::sync::atomic::Ordering;
use std::time::Duration;

use friday_core::agent::{
    AgentNotice, NO_SCREEN, RESULT_LIMIT, ToolHandlerKind, ToolRegistry, refusal, without_screen,
};
use friday_core::voice::{ToolResponse, VoiceEvent, VoiceInput};
use friday_setup::platform::Platform;
use friday_setup::tools::{DeclarationOptions, declarations};
use serde_json::{Map, Value, json};

fn resp_val(map: &ToolResponse) -> Value {
    Value::Object(map.clone())
}

#[test]
fn every_declared_voice_tool_has_a_registry_entry_and_label() {
    for platform in [Platform::Mac, Platform::Windows, Platform::Linux] {
        let decls = declarations(&DeclarationOptions::voice(platform));
        assert_ne!(decls.len(), 0);
        for decl in decls {
            let name = decl.get("name").and_then(Value::as_str).unwrap();
            assert!(
                ToolRegistry::lookup(name).is_some(),
                "declared voice tool '{name}' ({platform:?}) is missing from ToolRegistry"
            );
            let label = ToolRegistry::describe(name, &json!({}));
            assert!(!label.is_empty(), "empty label for '{name}'");
        }
    }
    assert_eq!(
        ToolRegistry::lookup("web_search"),
        Some(ToolHandlerKind::Implemented)
    );
}

#[test]
fn finished_normalizes_status_message_and_truncates_oversized_payloads() {
    let ok = ToolRegistry::finished(json!({ "ok": true, "note": "saved", "count": 2 }));
    assert_eq!(ok.get("status"), Some(&json!("ok")));
    assert_eq!(ok.get("message"), Some(&json!("saved")));
    assert_eq!(ok.get("count"), Some(&json!(2)));
    assert!(ok.get("ok").is_none());
    assert!(ok.get("note").is_none());

    let err = ToolRegistry::finished(json!({ "error": "boom" }));
    assert_eq!(err.get("status"), Some(&json!("error")));
    assert_eq!(err.get("message"), Some(&json!("boom")));
    assert!(err.get("error").is_none());

    let big = ToolRegistry::finished(json!({ "text": "x".repeat(RESULT_LIMIT + 500) }));
    assert_eq!(big.get("status"), Some(&json!("ok")));
    assert!(big.get("result_start").and_then(Value::as_str).is_some());
    assert!(
        big.get("message")
            .and_then(Value::as_str)
            .is_some_and(|m| m.contains("Cut to the first"))
    );
}

#[test]
fn without_screen_and_refusal_match_swift_rules() {
    let mut look = Map::new();
    look.insert("name".to_owned(), json!("look_at_screen"));
    look.insert("response".to_owned(), json!({ "status": "ok" }));
    let mut responses: Vec<ToolResponse> = vec![look];
    without_screen(&mut responses);
    let first = resp_val(responses.first().unwrap());
    assert_eq!(first.pointer("/response/status"), Some(&json!("error")));
    assert_eq!(first.pointer("/response/screen"), Some(&json!(NO_SCREEN)));

    let mut narrated = BTreeSet::new();
    narrated.insert("computer_use_drive".to_owned());
    assert!(refusal("look_at_screen", true, &narrated).is_some());
    assert!(refusal("computer_use_drive", true, &narrated).is_some());
    assert!(refusal("draw", true, &narrated).is_none());
    assert!(refusal("look_at_screen", false, &narrated).is_none());
}

fn tool_call(id: &str, name: &str, args: &Value) -> Map<String, Value> {
    serde_json::from_value(json!({ "id": id, "name": name, "args": args })).unwrap()
}

#[tokio::test(start_paused = true)]
async fn tool_dispatch_handles_implemented_and_refuses_later_tools_explicitly() {
    let h = agent_common::spawn_harness(true, None, None);
    let mut notices = h.agent.subscribe_notices();
    h.agent.start();
    h.factory.ready.store(true, Ordering::Release);
    h.tx.send(VoiceEvent::Ready { resumed: false })
        .await
        .unwrap();
    assert_eq!(
        notices.recv().await.unwrap(),
        AgentNotice::Ready { resumed: false }
    );

    let calls = vec![
        tool_call(
            "c1",
            "remember",
            &json!({ "text": "Favourite editor is Zed", "kind": "preference" }),
        ),
        tool_call(
            "c2",
            "recall",
            &json!({ "query": "Zed", "scope": "memory" }),
        ),
        tool_call("c3", "friday_guide", &json!({ "topic": "talk" })),
        tool_call("c4", "read_field", &json!({})),
        tool_call("c5", "look_at_screen", &json!({})),
    ];
    h.tx.send(VoiceEvent::ToolCalls(calls)).await.unwrap();

    let responses = loop {
        tokio::task::yield_now().await;
        let found = h
            .factory
            .sent
            .lock()
            .unwrap()
            .iter()
            .find_map(|item| match item {
                VoiceInput::ToolResponses { responses, .. } => Some(responses.clone()),
                _ => None,
            });
        if let Some(res) = found {
            break res;
        }
        tokio::time::advance(Duration::from_millis(5)).await;
    };

    let vals: Vec<Value> = responses.iter().map(resp_val).collect();
    assert_eq!(vals.len(), 5);
    assert_eq!(
        vals.first().unwrap().pointer("/response/status"),
        Some(&json!("ok"))
    );
    assert_eq!(
        vals.first().unwrap().pointer("/response/stored"),
        Some(&json!(true))
    );
    assert_eq!(
        vals.get(1).unwrap().pointer("/response/status"),
        Some(&json!("ok"))
    );
    assert!(
        vals.get(1)
            .unwrap()
            .pointer("/response/memories/0/text")
            .and_then(Value::as_str)
            .is_some_and(|t| t.contains("Zed"))
    );
    assert_eq!(
        vals.get(2).unwrap().pointer("/response/status"),
        Some(&json!("ok"))
    );
    assert_eq!(
        vals.get(3).unwrap().pointer("/response/status"),
        Some(&json!("error"))
    );
    assert!(
        vals.get(3)
            .unwrap()
            .pointer("/response/message")
            .and_then(Value::as_str)
            .is_some_and(|m| m.contains("not available on this system yet"))
    );
    assert_eq!(
        vals.get(4).unwrap().pointer("/response/status"),
        Some(&json!("error"))
    );
    assert_eq!(
        vals.get(4).unwrap().pointer("/response/screen"),
        Some(&json!(NO_SCREEN))
    );
    h.agent.shutdown().await;
}
