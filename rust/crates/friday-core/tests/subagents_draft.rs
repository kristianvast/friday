use std::collections::BTreeMap;
use std::error::Error;
use std::fs;
use std::sync::Arc;
use std::time::Duration;

use friday_core::connections::ConnectedServices;
use friday_core::home::FridayHome;
use friday_core::settings::{Settings, parse_cli_overrides};
use friday_core::subagents::FridayAgents;
use friday_core::subagents::draft::{
    FINDER_SELECTION_UNAVAILABLE, build_draft_url, normalize_and_validate_paths,
};
use friday_core::subagents::selftest_mock::MockDeskRunner;
use serde_json::{Value, json};
use tempfile::tempdir;
use url::Url;

type TestResult = Result<(), Box<dyn Error>>;

fn scratch_home() -> Result<(tempfile::TempDir, FridayHome, Arc<Settings>), Box<dyn Error>> {
    let dir = tempdir()?;
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None)?;
    let settings = Arc::new(Settings::load(&home, parse_cli_overrides::<&str>(&[]))?);
    Ok((dir, home, settings))
}

#[test]
fn draft_url_encodes_special_non_ascii_and_attachments_and_defaults_provider() -> TestResult {
    let goal = "Fix A+B & øl café";
    let folder = r"C:\Users\dev\my project+1";
    let attachments = vec![
        r"C:\Users\dev\a+b & c.png".to_owned(),
        "/tmp/notat øl.txt".to_owned(),
    ];
    let default_url = build_draft_url(goal, folder, "", &attachments);

    assert!(default_url.starts_with("https://app.t3.codes/new?"));
    assert!(!default_url.contains('+'), "raw '+' must be encoded as %2B");
    assert!(default_url.contains("%2B"));
    assert!(default_url.contains("%26"));
    assert!(default_url.contains("%20"));

    let parsed = Url::parse(&default_url)?;
    let mut singles = BTreeMap::new();
    let mut attached = Vec::new();
    for (k, v) in parsed.query_pairs() {
        if k == "attach" {
            attached.push(v.into_owned());
        } else {
            singles.insert(k.into_owned(), v.into_owned());
        }
    }
    assert_eq!(singles.get("prompt").map(String::as_str), Some(goal));
    assert_eq!(singles.get("project").map(String::as_str), Some(folder));
    assert_eq!(singles.get("provider").map(String::as_str), Some("omo"));
    assert_eq!(attached, attachments);

    let casual_url = build_draft_url("Quick check", "/home/dev/app", "casual", &[]);
    let casual_parsed = Url::parse(&casual_url)?;
    let casual_params: BTreeMap<String, String> = casual_parsed
        .query_pairs()
        .map(|(k, v)| (k.into_owned(), v.into_owned()))
        .collect();
    assert_eq!(
        casual_params.get("provider").map(String::as_str),
        Some("casual")
    );
    Ok(())
}

#[test]
fn attached_path_validation_trims_expands_tilde_and_rejects_missing_or_folders() -> TestResult {
    let dir = tempdir()?;
    let file = dir.path().join("notes.txt");
    let sub = dir.path().join("subdir");
    fs::write(&file, "hello")?;
    fs::create_dir_all(&sub)?;

    let file_str = file.to_string_lossy().into_owned();
    let sub_str = sub.to_string_lossy().into_owned();
    let missing_str = dir.path().join("absent.txt").to_string_lossy().into_owned();

    let ok = normalize_and_validate_paths(&[
        "   ".to_owned(),
        String::new(),
        format!("  {file_str}  "),
    ])?;
    assert_eq!(ok, vec![file_str]);

    let missing_err = normalize_and_validate_paths(std::slice::from_ref(&missing_str))
        .err()
        .ok_or("expected missing file error")?;
    assert_eq!(missing_err, format!("No file at {missing_str}."));

    let dir_err = normalize_and_validate_paths(std::slice::from_ref(&sub_str))
        .err()
        .ok_or("expected folder error")?;
    assert_eq!(
        dir_err,
        format!("{sub_str} is a folder; attach files, not folders.")
    );

    if let Some(home) = dirs::home_dir() {
        let leaf = ".friday-nonexistent-tilde-check-9311d69";
        let tilde_err = normalize_and_validate_paths(&[format!("~/{leaf}")])
            .err()
            .ok_or("expected tilde missing error")?;
        let expected = home.join(leaf).to_string_lossy().into_owned();
        assert_eq!(tilde_err, format!("No file at {expected}."));
    }
    Ok(())
}

#[tokio::test]
async fn draft_handoff_opens_link_with_attachments_without_starting_a_job() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let note = project.join("spec+1.md");
    fs::write(&note, "spec")?;
    let proj_str = project.to_string_lossy().into_owned();
    let note_str = note.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    sa.set_desk(Some(mock.desk()));
    sa.set_timing(Duration::ZERO, Duration::ZERO);

    let reply = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Refactor A+B & tests",
                "folder": proj_str,
                "kind": "casual",
                "files": [" ", note_str],
                "draft": true
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;

    assert_eq!(reply.get("drafted").and_then(Value::as_bool), Some(true));
    assert_eq!(
        reply.get("message").and_then(Value::as_str),
        Some(
            "The draft is open in Friday Chat for the user to read and send. Nothing runs until they send it."
        )
    );
    assert_eq!(sa.jobs(), Vec::new(), "draft must not create a job");
    assert_eq!(sa.heads(), Vec::new(), "draft must not create a head");

    let calls = mock.calls();
    assert!(!calls.contains("start"), "draft must not run thread start");
    let expected_url = build_draft_url(
        "Refactor A+B & tests",
        &proj_str,
        "casual",
        std::slice::from_ref(&note_str),
    );
    assert!(
        calls.contains(&expected_url),
        "expected launch call with {expected_url}, got: {calls}"
    );
    Ok(())
}

#[tokio::test]
async fn normal_handoff_appends_attached_file_lines_to_launch_goal() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let f1 = project.join("a.rs");
    let f2 = project.join("b.rs");
    fs::write(&f1, "fn a() {}")?;
    fs::write(&f2, "fn b() {}")?;
    let proj_str = project.to_string_lossy().into_owned();
    let f1_str = f1.to_string_lossy().into_owned();
    let f2_str = f2.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    mock.set_added(true);
    mock.set_state("ready_result");
    sa.set_desk(Some(mock.desk()));
    sa.set_timing(Duration::ZERO, Duration::ZERO);

    let started = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Merge these two files",
                "folder": proj_str,
                "kind": "casual",
                "files": [f1_str, f2_str]
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(started.get("started").and_then(Value::as_bool), Some(true));
    sa.idle().await;

    let calls = mock.calls();
    let expected =
        format!("Merge these two files\n[Attached file: {f1_str}]\n[Attached file: {f2_str}]");
    assert!(
        calls.contains(&expected),
        "expected launch goal with attached file lines, got: {calls}"
    );
    assert_eq!(
        sa.jobs().first().map(|j| j.goal.as_str()),
        Some("Merge these two files")
    );
    Ok(())
}

#[tokio::test]
async fn handoff_refuses_finder_selection_and_reports_draft_launch_failure() -> TestResult {
    let (dir, home, settings) = scratch_home()?;
    let project = dir.path().join("myproj");
    fs::create_dir_all(&project)?;
    let proj_str = project.to_string_lossy().into_owned();

    let services = ConnectedServices::new(home, settings, None);
    let sa = services.subagents.as_ref().ok_or("missing subagents")?;
    let mock = MockDeskRunner::new(proj_str.clone());
    sa.set_desk(Some(mock.desk()));

    let refused = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Attach selected",
                "folder": proj_str,
                "finder_selection": true,
                "draft": true
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    assert_eq!(
        refused.get("error").and_then(Value::as_str),
        Some(FINDER_SELECTION_UNAVAILABLE)
    );
    assert_eq!(sa.jobs(), Vec::new());
    assert_eq!(mock.calls(), "");

    let broken_desk = FridayAgents::with_runner(vec![], vec![], Arc::new(mock));
    sa.set_desk(Some(broken_desk));
    let failed = services
        .dispatch_tool(
            "hand_off_task",
            &json!({
                "goal": "Draft something",
                "folder": proj_str,
                "draft": true
            }),
        )
        .await
        .ok_or("missing hand_off_task")?;
    let err = failed.get("error").and_then(Value::as_str).unwrap_or("");
    assert!(
        err.starts_with("Could not open the draft:"),
        "expected launch failure error, got: {failed}"
    );
    assert_eq!(sa.jobs(), Vec::new());
    Ok(())
}
