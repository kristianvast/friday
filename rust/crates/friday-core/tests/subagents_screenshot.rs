use std::error::Error;
use std::fs;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use friday_core::connections::ConnectedServices;
use friday_core::home::FridayHome;
use friday_core::settings::{Settings, parse_cli_overrides};
use friday_core::subagents::selftest_mock::MockDeskRunner;
use friday_core::subagents::{ScreenshotCapturer, SubagentFuture};
use serde_json::{Value, json};
use tempfile::tempdir;
use url::Url;

type TestResult = Result<(), Box<dyn Error>>;

#[derive(Debug)]
struct FakeCapturer {
    result: Result<Vec<u8>, String>,
}

impl ScreenshotCapturer for FakeCapturer {
    fn capture_jpeg(&self) -> SubagentFuture<'_, Result<Vec<u8>, String>> {
        let res = self.result.clone();
        Box::pin(async move { res })
    }
}

fn scratch_home() -> Result<(tempfile::TempDir, FridayHome, Arc<Settings>), Box<dyn Error>> {
    let dir = tempdir()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    let settings = Arc::new(Settings::load(&home, parse_cli_overrides::<&str>(&[]))?);
    Ok((dir, home, settings))
}

#[tokio::test]
async fn normal_handoff_with_screenshot_stages_image_and_appends_attached_line() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let note = project.join("note.txt");
    fs::write(&note, "hello")?;
    let proj_str = project.to_string_lossy().into_owned();
    let note_str = note.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    mock.set_added(true);
    mock.set_state("ready_result");
    sa.set_desk(Some(mock.desk()));
    sa.set_timing(Duration::ZERO, Duration::ZERO);
    sa.set_screenshot(Some(Arc::new(FakeCapturer {
        result: Ok(b"\xff\xd8\xff\xe0fake-jpeg".to_vec()),
    })));

    let started = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Fix the layout bug",
                "folder": proj_str,
                "kind": "casual",
                "screenshot": true,
                "files": [note_str]
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(started.get("started").and_then(Value::as_bool), Some(true));
    sa.idle().await;

    let job_id = sa.jobs().first().ok_or("missing job")?.id.clone();
    let expected_shot = dir
        .path()
        .join("handoff-attachments")
        .join(format!("friday-handoff-{job_id}.jpg"));
    assert!(
        expected_shot.is_file(),
        "staged screenshot should exist at {}",
        expected_shot.display()
    );
    assert_eq!(fs::read(&expected_shot)?, b"\xff\xd8\xff\xe0fake-jpeg");

    let calls = mock.calls();
    let expected = format!(
        "Fix the layout bug\n[Attached file: {}]\n[Attached file: {note_str}]",
        expected_shot.display()
    );
    assert!(
        calls.contains(&expected),
        "expected screenshot first then file in launch goal, got: {calls}"
    );
    Ok(())
}

#[tokio::test]
async fn draft_handoff_with_screenshot_puts_staged_image_as_first_attach() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let note = project.join("spec.md");
    fs::write(&note, "spec")?;
    let proj_str = project.to_string_lossy().into_owned();
    let note_str = note.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    sa.set_desk(Some(mock.desk()));
    sa.set_screenshot(Some(Arc::new(FakeCapturer {
        result: Ok(b"\x89PNG\r\n\x1a\nfake-png".to_vec()),
    })));

    let reply = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Draft with screenshot",
                "folder": proj_str,
                "screenshot": true,
                "files": [note_str],
                "draft": true
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(reply.get("drafted").and_then(Value::as_bool), Some(true));
    assert_eq!(sa.jobs(), Vec::new());

    let calls = mock.calls();
    let url_str = calls
        .strip_prefix("launch ")
        .ok_or("expected launch call with draft URL")?;
    let parsed = Url::parse(url_str)?;
    let attaches: Vec<String> = parsed
        .query_pairs()
        .filter(|(k, _)| k == "attach")
        .map(|(_, v)| v.into_owned())
        .collect();
    let [first, second] = attaches.as_slice() else {
        return Err(format!("expected screenshot + file, got: {attaches:?}").into());
    };
    let shot_path = Path::new(first);
    assert!(shot_path.is_file());
    assert_eq!(shot_path.extension().and_then(|e| e.to_str()), Some("png"));
    assert_eq!(fs::read(shot_path)?, b"\x89PNG\r\n\x1a\nfake-png");
    assert_eq!(second, &note_str);
    Ok(())
}

#[tokio::test]
async fn screenshot_capture_failure_continues_without_screenshot_like_mac() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let proj_str = project.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    mock.set_added(true);
    mock.set_state("ready_result");
    sa.set_desk(Some(mock.desk()));
    sa.set_timing(Duration::ZERO, Duration::ZERO);
    sa.set_screenshot(Some(Arc::new(FakeCapturer {
        result: Err("screen permission denied".to_owned()),
    })));

    let draft = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Draft without shot",
                "folder": proj_str,
                "screenshot": true,
                "draft": true
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(draft.get("drafted").and_then(Value::as_bool), Some(true));
    assert!(!mock.calls().contains("attach="));

    mock.clear_calls();
    let started = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Job without shot",
                "folder": proj_str,
                "kind": "casual",
                "screenshot": true
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(started.get("started").and_then(Value::as_bool), Some(true));
    sa.idle().await;
    assert!(!mock.calls().contains("[Attached file:"));
    Ok(())
}
