use std::collections::BTreeMap;
use std::error::Error;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime};

use friday_core::home::FridayHome;
use friday_core::memory::Memory;
use friday_core::settings::Settings;
use friday_core::talk::{GestureEvent, Route};
use friday_core::writer::{
    ClarifyTurn, DictationTranscriber, FIELD_FACE_ENABLED_KEY, FieldFacePhase, Generation,
    MemoryFixtureHarness, MemoryTextField, NullWindowContext, PayloadContext, Replacement, Scope,
    VoiceFaceInput, WriterDeps, WriterError, WriterFuture, WriterMode, WriterModel,
    WriterModelInput, WriterOutcome, WriterService, WriterTarget, WriterToolHandler,
    apply_replacement, build_payload, classify_request, compute_field_face, format_edit_bar_words,
    is_blank, is_draft_unfinished, parse_generation, run_writer_scenarios,
};
use friday_platform::{CharRange, FieldText, Rect};
use serde_json::{Value, json};
use tempfile::tempdir;

type TestResult = Result<(), Box<dyn Error>>;

#[derive(Debug)]
struct FixedModel(Value);

impl WriterModel for FixedModel {
    fn generate(&self, _input: WriterModelInput) -> WriterFuture<'_, Result<Value, WriterError>> {
        let reply = self.0.clone();
        Box::pin(async move { Ok(reply) })
    }
}

#[derive(Debug)]
struct FakeDictation(Result<String, WriterError>);

impl DictationTranscriber for FakeDictation {
    fn transcribe_pcm_16k<'a>(
        &'a self,
        _samples: &'a [f32],
    ) -> WriterFuture<'a, Result<String, WriterError>> {
        let out = self.0.clone();
        Box::pin(async move { out })
    }
}

fn target(text: &str, start: usize, len: usize) -> WriterTarget {
    WriterTarget {
        app: "Notes".to_owned(),
        text: text.to_owned(),
        selection: CharRange { start, len },
        bounds: Some(Rect {
            x: 100.0,
            y: 120.0,
            width: 320.0,
            height: 40.0,
        }),
        paste: false,
        secure: false,
    }
}

#[test]
fn blank_treats_zero_width_and_whitespace_as_empty() {
    assert!(is_blank(""));
    assert!(is_blank(" \t\n\u{200B}\u{200C}\u{200D}\u{FEFF}"));
    assert!(!is_blank("\u{200B}a"));
}

#[test]
fn classify_and_payload_mirror_live_swift_contract() {
    let empty_req = classify_request(target("\u{200B}  ", 0, 0), None, false, Vec::new());
    assert_eq!(empty_req.scope, Scope::Reply);
    let (empty_payload, _, _) = build_payload(&PayloadContext {
        request: &empty_req,
        window_text: "Alex: lunch?",
        memory_text: "",
        style_text: "casual",
    });
    assert_eq!(empty_payload.get("field_empty"), Some(&json!(true)));
    assert_eq!(empty_payload.get("field"), Some(&json!("")));
    assert_eq!(empty_payload.get("app"), Some(&json!("Notes")));
    assert_eq!(empty_payload.get("input"), Some(&json!("")));
    assert_eq!(empty_payload.get("dictated"), Some(&json!(false)));

    let ask_req = classify_request(
        target("Line 1\n  /f 6 * 7\nLine 3", 12, 0),
        None,
        false,
        Vec::new(),
    );
    assert_eq!(ask_req.scope, Scope::Ask);
    assert_eq!(
        apply_replacement(&ask_req.target.text, ask_req.range, "42"),
        "Line 1\n42\nLine 3"
    );

    let edit_req = classify_request(
        target("Token ghp_1234567890abcdef", 6, 4),
        Some("fix ghp_1234567890abcdef".to_owned()),
        true,
        vec![ClarifyTurn {
            question: "Keep?".to_owned(),
            answer: "Yes".to_owned(),
        }],
    );
    assert_eq!(edit_req.scope, Scope::Selection);
    let (masked, _, can_clarify) = build_payload(&PayloadContext {
        request: &edit_req,
        window_text: "",
        memory_text: "",
        style_text: "",
    });
    assert!(can_clarify);
    assert_eq!(masked.get("dictated"), Some(&json!(true)));
    assert_eq!(masked.get("input"), Some(&json!("fix [redacted]")));
    assert!(
        !masked
            .get("field")
            .and_then(Value::as_str)
            .unwrap_or("")
            .contains("ghp_")
    );
}

#[test]
fn parse_generation_promotes_unfinished_prefix_replace_to_insert_and_enforces_clarify_limit() {
    let req = classify_request(target("Let's meet at", 13, 0), None, false, Vec::new());
    assert!(is_draft_unfinished(req.scope, "Let's meet at", ""));
    let promoted = parse_generation(
        &json!({ "operation": "replace", "text": "Let's meet at 3 pm." }),
        &req,
        true,
        true,
    );
    assert_eq!(
        promoted,
        Ok(Generation::Replace(Replacement {
            text: " 3 pm.".to_owned(),
            insert: true,
            erase: 0,
        }))
    );

    let capped = parse_generation(
        &json!({ "operation": "clarify", "text": "Which day?" }),
        &req,
        false,
        false,
    );
    assert_eq!(
        capped,
        Err(WriterError::ClarifyLimit("Which day?".to_owned()))
    );

    let bad_insert = parse_generation(
        &json!({ "operation": "insert", "text": "hi" }),
        &classify_request(target("", 0, 0), None, false, Vec::new()),
        false,
        true,
    );
    assert_eq!(bad_insert, Err(WriterError::BadOperation));
}

#[test]
fn field_face_respects_setting_busy_edit_bar_and_typing_bounce() -> TestResult {
    let dir = tempdir()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let mut off_override = BTreeMap::new();
    off_override.insert(FIELD_FACE_ENABLED_KEY.to_owned(), "false".to_owned());
    let settings_off = Settings::load(&home, off_override)?;
    let settings_on = Settings::load(&home, BTreeMap::new())?;

    let field = FieldText {
        app: "Notes".to_owned(),
        text: "hello".to_owned(),
        selection: CharRange { start: 5, len: 0 },
        bounds: Some(Rect {
            x: 200.0,
            y: 300.0,
            width: 300.0,
            height: 36.0,
        }),
        secure: false,
        readable: true,
    };
    let earlier = Instant::now();
    let now = earlier + Duration::from_millis(40);
    assert!(
        !compute_field_face(
            &settings_off,
            &WriterMode::Hidden,
            None,
            Some(&field),
            VoiceFaceInput::default(),
            None,
            now
        )
        .visible
    );
    let bounce = compute_field_face(
        &settings_on,
        &WriterMode::Hidden,
        None,
        Some(&field),
        VoiceFaceInput::default(),
        Some(earlier),
        now,
    );
    assert!(bounce.visible && bounce.phase == FieldFacePhase::Speaking && bounce.out_level > 0.5);
    assert!(
        !compute_field_face(
            &settings_on,
            &WriterMode::Thinking,
            None,
            Some(&field),
            VoiceFaceInput::default(),
            None,
            now
        )
        .visible
    );
    Ok(())
}

#[tokio::test]
async fn dictation_and_recent_words_and_tool_handler_work_end_to_end() -> TestResult {
    let dir = tempdir()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let memory = Arc::new(Memory::new(home.path()));
    let field = Arc::new(MemoryTextField::default());
    field.set_view("", CharRange { start: 0, len: 0 });
    let service = WriterService::new(WriterDeps {
        field: Arc::clone(&field) as Arc<dyn friday_platform::TextField>,
        model: Arc::new(FixedModel(json!({
            "operation": "replace",
            "text": "Move the meeting to Thursday afternoon."
        }))),
        memory,
        settings,
        window_context: Arc::new(NullWindowContext),
        dictation: Arc::new(FakeDictation(Ok(
            "Please move the meeting to Thursday afternoon.".to_owned(),
        ))),
    });

    assert_eq!(service.route_for_press(false), Route::Field);
    let _opened = service.handle_gesture(GestureEvent::Edit, "").await?;
    assert_eq!(service.route_for_press(false), Route::Editor);

    let outcome = service.dictate_pcm_16k(&[0.0; 160], "", false).await?;
    assert!(matches!(
        outcome,
        WriterOutcome::Applied {
            scope: Scope::Edit,
            ..
        }
    ));
    assert_eq!(field.view_text(), "Move the meeting to Thursday afternoon.");
    assert!(service.recent_words().contains("Thursday afternoon"));
    assert_eq!(
        service.recent_words_at(SystemTime::now() + Duration::from_secs(16 * 60)),
        ""
    );
    assert!(format_edit_bar_words("hi", "Notes", 0).contains("just now in Notes"));

    let read = service.call("read_field", &json!({})).await;
    assert_eq!(
        read.get("text"),
        Some(&json!("Move the meeting to Thursday afternoon."))
    );
    let written = service
        .call(
            "write_text",
            &json!({ "text": "Done.", "replace_all": true }),
        )
        .await;
    assert_eq!(written.get("written"), Some(&json!(5)));
    assert_eq!(field.view_text(), "Done.");
    Ok(())
}

#[tokio::test]
async fn writer_selftest_scenarios_pass_on_memory_fixture() -> TestResult {
    let dir = tempdir()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);
    let harness = Arc::new(MemoryFixtureHarness::default());
    assert!(run_writer_scenarios(&home, &settings, &[], harness).await);
    Ok(())
}
