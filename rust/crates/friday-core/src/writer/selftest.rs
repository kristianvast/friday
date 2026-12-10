use std::fmt::Write as _;
use std::sync::Arc;
use std::time::Duration;

use friday_platform::CharRange;
use serde_json::{Value, json};

use crate::home::FridayHome;
use crate::memory::Memory;
use crate::settings::Settings;

use super::ports::{NullDictationTranscriber, NullWindowContext, WriterModel};
use super::selftest_fixture::{MemoryFixtureHarness, WriterFixtureHarness};
use super::selftest_flows::run_panel_and_safety_flows;
use super::selftest_gestures::run_gesture_matrix;
use super::selftest_mock::{ScriptedWriterModel, build_live_or_mock_model};
use super::service::{WriterDeps, WriterService};
use super::types::{Scope, WriterOutcome};

struct ScopeCase<'a> {
    name: &'a str,
    text: &'a str,
    selection: CharRange,
    instruction: Option<&'a str>,
    expected_scope: Scope,
    expected_text: &'a str,
    reply_json: Value,
}

async fn run_scope_case(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
    case: ScopeCase<'_>,
) -> bool {
    let Some(target) = harness.set_view(case.text, case.selection) else {
        eprintln!("writer {}: no target", case.name);
        return false;
    };
    let reply = case.reply_json;
    scripted.set(move |_| Ok(reply.clone()));
    let out = writer
        .run_direct(target, case.instruction.map(str::to_owned), false)
        .await;
    let got = harness.view_text();
    let ok = matches!(
        out,
        Ok(WriterOutcome::Applied { scope, .. }) if scope == case.expected_scope
    ) && got == case.expected_text;
    if !ok {
        eprintln!(
            "writer {}: out={out:?} got={got:?} notice={}",
            case.name,
            writer.notice()
        );
    }
    ok
}

async fn run_scope_cases(
    writer: &WriterService,
    scripted: &Arc<ScriptedWriterModel>,
    harness: &Arc<dyn WriterFixtureHarness>,
) -> [(&'static str, bool); 6] {
    let cases = [
        ScopeCase {
            name: "reply",
            text: "",
            selection: CharRange { start: 0, len: 0 },
            instruction: None,
            expected_scope: Scope::Reply,
            expected_text: "Sounds good, see you at 3.",
            reply_json: json!({ "operation": "replace", "text": "Sounds good, see you at 3." }),
        },
        ScopeCase {
            name: "fix",
            text: "i can meet tomorow.",
            selection: CharRange { start: 19, len: 0 },
            instruction: None,
            expected_scope: Scope::Draft,
            expected_text: "I can meet tomorrow.",
            reply_json: json!({ "operation": "replace", "text": "I can meet tomorrow." }),
        },
        ScopeCase {
            name: "selection",
            text: "Hello wrld, how are you?",
            selection: CharRange { start: 6, len: 4 },
            instruction: None,
            expected_scope: Scope::Selection,
            expected_text: "Hello world, how are you?",
            reply_json: json!({ "operation": "replace", "text": "world" }),
        },
        ScopeCase {
            name: "continue",
            text: "Let's meet at",
            selection: CharRange { start: 13, len: 0 },
            instruction: None,
            expected_scope: Scope::Draft,
            expected_text: "Let's meet at 3 pm tomorrow.",
            reply_json: json!({ "operation": "insert", "text": " 3 pm tomorrow." }),
        },
        ScopeCase {
            name: "ask",
            text: "Notes\n/f what is 6 times 7",
            selection: CharRange { start: 26, len: 0 },
            instruction: None,
            expected_scope: Scope::Ask,
            expected_text: "Notes\n42",
            reply_json: json!({ "operation": "replace", "text": "42" }),
        },
        ScopeCase {
            name: "edit",
            text: "hey can u send it",
            selection: CharRange { start: 17, len: 0 },
            instruction: Some("make it formal"),
            expected_scope: Scope::Edit,
            expected_text: "Could you please send it?",
            reply_json: json!({ "operation": "replace", "text": "Could you please send it?" }),
        },
    ];
    let mut results = [("", false); 6];
    for (slot, case) in results.iter_mut().zip(cases) {
        let name = case.name;
        let ok = run_scope_case(writer, scripted, harness, case).await;
        *slot = (name, ok);
    }
    results
}

pub async fn run_writer_scenarios(
    home: &FridayHome,
    settings: &Arc<Settings>,
    args: &[String],
    harness: Arc<dyn WriterFixtureHarness>,
) -> bool {
    let gestures = run_gesture_matrix();
    let scripted = Arc::new(ScriptedWriterModel::default());
    let memory = Arc::new(Memory::new(home.path()));
    let writer = WriterService::new(WriterDeps {
        field: harness.text_field(),
        model: Arc::clone(&scripted) as Arc<dyn WriterModel>,
        memory: Arc::clone(&memory),
        settings: Arc::clone(settings),
        window_context: Arc::new(NullWindowContext),
        dictation: Arc::new(NullDictationTranscriber),
    });

    let scopes = run_scope_cases(&writer, &scripted, &harness).await;
    let flows = run_panel_and_safety_flows(&writer, &scripted, &harness).await;
    let live = run_live_check(home, settings, &memory, args, &harness).await;

    let mut summary = format!("writer: gestures {gestures}");
    for (name, ok) in scopes.into_iter().chain(flows) {
        let _written = write!(summary, " {name} {ok}");
    }
    let _written = write!(summary, " live {live}");
    println!("{summary}");

    gestures && scopes.into_iter().all(|(_, ok)| ok) && flows.into_iter().all(|(_, ok)| ok) && live
}

async fn run_live_check(
    home: &FridayHome,
    settings: &Arc<Settings>,
    memory: &Arc<Memory>,
    args: &[String],
    harness: &Arc<dyn WriterFixtureHarness>,
) -> bool {
    let require_live = args.iter().any(|arg| arg == "--live");
    let Some((model, mock_handle)) =
        build_live_or_mock_model(home, settings, memory, require_live).await
    else {
        return false;
    };
    let _stop = scopeguard::guard(mock_handle, |handle| {
        if let Some(handle) = handle {
            handle.abort();
        }
    });
    let draft = "i can meet tomorow at 3 if that work for you.";
    let Some(target) = harness.set_view(
        draft,
        CharRange {
            start: draft.chars().count(),
            len: 0,
        },
    ) else {
        return false;
    };
    let live_writer = WriterService::new(WriterDeps {
        field: harness.text_field(),
        model,
        memory: Arc::clone(memory),
        settings: Arc::clone(settings),
        window_context: Arc::new(NullWindowContext),
        dictation: Arc::new(NullDictationTranscriber),
    });
    match tokio::time::timeout(
        Duration::from_secs(30),
        live_writer.run_direct(target, None, false),
    )
    .await
    {
        Ok(Ok(WriterOutcome::Applied { .. })) => {
            let result = harness.view_text();
            println!("writer live: {result}");
            !result.trim().is_empty() && result != draft
        }
        Ok(other) => {
            eprintln!("writer live failed: {other:?}");
            false
        }
        Err(_) => {
            eprintln!("writer live timed out after 30s");
            false
        }
    }
}

pub async fn selftest(home: &FridayHome, settings: &Arc<Settings>, args: &[String]) -> bool {
    let harness = Arc::new(MemoryFixtureHarness::default());
    run_writer_scenarios(home, settings, args, harness).await
}
