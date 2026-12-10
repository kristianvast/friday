use std::sync::Arc;

use friday_platform::CharRange;
use serde_json::{Value, json};

use super::selftest_fixture::WriterFixtureHarness;
use super::selftest_mock::ScriptedWriterModel;
use super::service::WriterService;
use super::types::{ClarifyTurn, Scope, WriterOutcome};

pub(super) async fn run_panel_and_safety_flows(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> [(&'static str, bool); 8] {
    let edit_panel = check_edit_panel(writer, scripted, harness).await;
    let guess_panel = check_guess_panel(writer, scripted, harness).await;
    let clarify_tap = check_clarify_tap(writer, scripted, harness).await;
    let clarify_edit = check_clarify_edit(writer, scripted, harness).await;
    let clarify_cancel = check_clarify_cancel(writer, scripted, harness).await;
    let refused = check_secure(writer, harness);
    let moved = check_moved(writer, scripted, harness).await;
    let tools = check_tools(writer, harness);
    [
        ("editPanel", edit_panel),
        ("guessPanel", guess_panel),
        ("clarifyTap", clarify_tap),
        ("clarifyEdit", clarify_edit),
        ("clarifyCancel", clarify_cancel),
        ("secure", refused),
        ("moved", moved),
        ("tools", tools),
    ]
}

async fn check_edit_panel(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    if harness
        .set_view("lunch?", CharRange { start: 6, len: 0 })
        .is_none()
        || writer.open_edit().is_err()
    {
        return false;
    }
    scripted.set(|_| Ok(json!({ "operation": "replace", "text": "Yes, 12 works!" })));
    let _out = writer.submit_edit("say yes at 12", true, false).await;
    let seen_input = scripted
        .last_payload()
        .and_then(|v| v.get("input").and_then(Value::as_str).map(str::to_owned));
    seen_input.as_deref() == Some("say yes at 12")
        && harness.view_text() == "Yes, 12 works!"
        && !writer.is_editing()
        && writer.recent_words().contains("say yes at 12")
}

async fn check_guess_panel(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    if harness
        .set_view("", CharRange { start: 0, len: 0 })
        .is_none()
        || writer.open_edit().is_err()
    {
        return false;
    }
    scripted.set(|_| Ok(json!({ "operation": "replace", "text": "On my way!" })));
    writer.dictate_discarded();
    let out = writer.send_edit("").await;
    matches!(
        out,
        Ok(WriterOutcome::Applied {
            scope: Scope::Reply,
            ..
        })
    ) && harness.view_text() == "On my way!"
        && !writer.is_editing()
}

async fn check_clarify_tap(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    let Some(target) = harness.set_view("", CharRange { start: 0, len: 0 }) else {
        return false;
    };
    scripted.set(|payload| {
        let empty = payload
            .get("clarifications")
            .and_then(Value::as_array)
            .is_none_or(Vec::is_empty);
        if empty {
            Ok(json!({ "operation": "clarify", "text": "11:00 or 2:30?" }))
        } else {
            Ok(json!({ "operation": "replace", "text": "2:30 works for me!" }))
        }
    });
    let first = writer.run_direct(target, None, false).await;
    if !matches!(first, Ok(WriterOutcome::Clarifying { .. }))
        || writer.clarify_question().as_deref() != Some("11:00 or 2:30?")
    {
        return false;
    }
    let _second = writer.submit_edit("2:30 works", false, false).await;
    let turns = scripted
        .last_payload()
        .and_then(|v| v.get("clarifications").cloned());
    turns
        == Some(json!([ClarifyTurn {
            question: "11:00 or 2:30?".to_owned(),
            answer: "2:30 works".to_owned(),
        }]))
        && harness.view_text() == "2:30 works for me!"
        && !writer.is_editing()
}

async fn check_clarify_edit(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    if harness
        .set_view("hey", CharRange { start: 3, len: 0 })
        .is_none()
        || writer.open_edit().is_err()
    {
        return false;
    }
    scripted.set(|payload| {
        let n = payload
            .get("clarifications")
            .and_then(Value::as_array)
            .map_or(0, Vec::len);
        match n {
            0 => Ok(json!({ "operation": "clarify", "text": "Formal or casual?" })),
            1 => Ok(json!({ "operation": "clarify", "text": "Include Sara?" })),
            _ => Ok(json!({
                "operation": "replace",
                "text": "Hey! 2:30 works, let's loop in Sara."
            })),
        }
    });
    let r1 = writer.submit_edit("reply to alex", false, false).await;
    let r2 = if matches!(r1, Ok(WriterOutcome::Clarifying { .. })) {
        writer.submit_edit("casual", false, false).await
    } else {
        Ok(WriterOutcome::Cancelled)
    };
    let r3 = if matches!(r2, Ok(WriterOutcome::Clarifying { .. })) {
        writer.submit_edit("yes", true, false).await
    } else {
        Ok(WriterOutcome::Cancelled)
    };
    matches!(r3, Ok(WriterOutcome::Applied { .. }))
        && harness.view_text() == "Hey! 2:30 works, let's loop in Sara."
        && !writer.is_editing()
}

async fn check_clarify_cancel(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    let Some(target) = harness.set_view("keep me", CharRange { start: 7, len: 0 }) else {
        return false;
    };
    scripted.set(|_| Ok(json!({ "operation": "clarify", "text": "Shorter or warmer?" })));
    let _r = writer
        .run_direct(target, Some("rewrite".to_owned()), false)
        .await;
    if !writer.is_editing() || writer.clarify_question().as_deref() != Some("Shorter or warmer?") {
        return false;
    }
    writer.cancel();
    !writer.is_editing() && writer.clarify_question().is_none() && harness.view_text() == "keep me"
}

fn check_secure(writer: &WriterService, harness: &Arc<dyn WriterFixtureHarness>) -> bool {
    harness.focus_secure("hunter2");
    writer.open_edit().is_err()
        && !writer.is_busy()
        && !writer.is_editing()
        && harness.secure_text() == "hunter2"
        && writer.notice().contains("password")
}

async fn check_moved(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    let Some(target) = harness.set_view("Keep this draft", CharRange { start: 15, len: 0 }) else {
        return false;
    };
    let move_harness = Arc::clone(harness);
    scripted.set(move |_| {
        move_harness.focus_secondary();
        Ok(json!({ "operation": "replace", "text": "Replaced while away" }))
    });
    let out = writer.run_direct(target, None, false).await;
    matches!(out, Ok(WriterOutcome::Applied { .. }))
        && harness.view_text() == "Keep this draft"
        && harness.field_text() == "Replaced while away"
}

fn check_tools(writer: &WriterService, harness: &Arc<dyn WriterFixtureHarness>) -> bool {
    if harness
        .set_view("Hi team, lunch at noon", CharRange { start: 3, len: 4 })
        .is_none()
    {
        return false;
    }
    let read = writer.read_field();
    let _inserted = writer.write_text("folks", false);
    let inserted = harness.view_text() == "Hi folks, lunch at noon";
    let result = writer.write_text("Lunch moved to 1.", true);
    read.get("selected").and_then(Value::as_str) == Some("team")
        && inserted
        && harness.view_text() == "Lunch moved to 1."
        && result.get("error").is_none()
}
