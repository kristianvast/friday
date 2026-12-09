use std::error::Error;
use std::fs;
use std::process::Command;
use std::sync::Mutex;

use friday_core::memory::{
    Memory, MemoryError, MemoryModel, ModelFuture, extract_json, gemini_json_response,
};
use rusqlite::Connection;
use serde_json::{Value, json};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

struct RecordingModel {
    reply: Value,
    seen: Mutex<Vec<(String, Value)>>,
}

impl RecordingModel {
    fn new(reply: Value) -> Self {
        Self {
            reply,
            seen: Mutex::new(Vec::new()),
        }
    }

    fn captured(&self) -> Vec<(String, Value)> {
        self.seen
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }
}

impl MemoryModel for RecordingModel {
    fn generate<'a>(&'a self, model: &'a str, body: Value) -> ModelFuture<'a> {
        self.seen
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .push((model.to_owned(), body));
        let response = gemini_json_response(&self.reply);
        Box::pin(async move { Ok::<Value, MemoryError>(response) })
    }
}

#[tokio::test]
async fn dream_enforces_four_link_cap_and_promotes_or_archives_inbox() -> TestResult {
    let dir = TempDir::new()?;
    let memory = Memory::new(dir.path());
    for idx in 1..=6 {
        assert!(memory.add(
            "fact",
            &format!("Stored note number {idx} about project alpha."),
            Some(&format!("Alpha note {idx}")),
            false,
        ));
    }
    assert!(memory.add(
        "fact",
        "Keep this lasting workflow.",
        Some("Lasting guess"),
        true
    ));
    assert!(memory.add(
        "fact",
        "Drop this one-off noise.",
        Some("Transient guess"),
        true
    ));

    let notes = memory.all_notes();
    let keep_id = notes
        .iter()
        .find(|n| n.title == "Lasting guess")
        .map(|n| n.id.clone())
        .ok_or("missing inbox keep")?;
    let drop_id = notes
        .iter()
        .find(|n| n.title == "Transient guess")
        .map(|n| n.id.clone())
        .ok_or("missing inbox drop")?;

    let model = RecordingModel::new(json!({
        "core": "- Works on project alpha",
        "archive": [],
        "delete": [],
        "rewrite": [{
            "id": "notes/alpha-note-2.md",
            "title": "Project alpha uses note two",
            "text": "Updated body for project alpha note two."
        }],
        "promote": [{
            "id": keep_id,
            "kind": "procedure",
            "title": "Follows lasting alpha workflow",
            "text": "Always run checks before merging project alpha."
        }],
        "links": [{
            "id": "notes/alpha-note-1.md",
            "links": [
                "notes/alpha-note-1.md",
                "notes/alpha-note-2.md",
                "notes/alpha-note-2.md",
                "notes/alpha-note-3.md",
                drop_id,
                "notes/does-not-exist.md",
                "notes/alpha-note-4.md",
                "notes/alpha-note-5.md",
                "notes/alpha-note-6.md"
            ]
        }]
    }));

    assert!(memory.dream(&model, true).await);
    let after = Memory::new(dir.path()).all_notes();
    assert!(!after.iter().any(|n| n.id.starts_with("inbox/")));

    let first_alpha = after
        .iter()
        .find(|n| n.id == "notes/alpha-note-1.md")
        .ok_or("missing alpha-note-1")?;
    assert_eq!(
        first_alpha.links,
        vec![
            "notes/alpha-note-2.md",
            "notes/alpha-note-3.md",
            "notes/alpha-note-4.md",
            "notes/alpha-note-5.md",
        ]
    );
    let second_alpha = after
        .iter()
        .find(|n| n.id == "notes/alpha-note-2.md")
        .ok_or("missing alpha-note-2")?;
    assert_eq!(second_alpha.title, "Project alpha uses note two");

    let promoted = after
        .iter()
        .find(|n| n.id == "notes/follows-lasting-alpha-workflow.md")
        .ok_or("missing promoted note")?;
    assert_eq!(promoted.kind, "procedure");

    let archive = fs::read_to_string(dir.path().join("memory/ARCHIVE.md"))?;
    assert!(archive.contains("Transient guess"));
    assert!(archive.contains("not kept from inbox"));
    Ok(())
}

#[tokio::test]
async fn learn_and_consolidate_send_gemini_requests_and_update_store() -> TestResult {
    let dir = TempDir::new()?;
    let memory = Memory::new(dir.path());
    let learn_model = RecordingModel::new(json!({
        "memories": [{
            "kind": "preference",
            "title": "Prefers Zed editor",
            "text": "The user edits Rust projects in Zed."
        }]
    }));

    memory
        .learn(
            &learn_model,
            "I use Zed for all my Rust projects.",
            "Got it.",
            &["read_file".to_owned()],
        )
        .await;
    let calls = learn_model.captured();
    assert_eq!(calls.len(), 1);
    let first_call = calls.first().ok_or("missing learn call")?;
    assert_eq!(first_call.0, friday_setup::config::MEMORY_MODEL);
    assert_eq!(
        first_call
            .1
            .pointer("/generationConfig/responseMimeType")
            .and_then(Value::as_str),
        Some("application/json")
    );
    assert!(
        memory
            .all_notes()
            .iter()
            .any(|n| n.id.starts_with("inbox/"))
    );

    let consolidate_model = RecordingModel::new(json!({
        "summary": "Configured Zed for Rust work.",
        "core": "- Uses Zed for Rust",
        "delete": [],
        "rewrite": []
    }));
    let core_before = memory.core();
    memory
        .consolidate(
            &consolidate_model,
            "User: I switched everything to Zed today for Rust development.",
        )
        .await;
    assert_eq!(memory.core(), core_before);
    assert!(
        memory
            .recent_sessions(5)
            .iter()
            .any(|s| s.contains("Configured Zed for Rust work."))
    );
    assert!(extract_json("```json\n{\"ok\":true}\n```").is_some());
    Ok(())
}

#[test]
fn migration_handles_core_profile_and_sqlite_and_git_cli_accepts_repo() -> TestResult {
    let dir = TempDir::new()?;
    fs::write(dir.path().join("core.md"), "- Line A\n- Shared line\n")?;
    fs::write(
        dir.path().join("profile.md"),
        "- Profile top\n- shared line\n",
    )?;
    let conn = Connection::open(dir.path().join("memory.sqlite"))?;
    conn.execute_batch(
        "CREATE TABLE memories(id INTEGER PRIMARY KEY, kind TEXT, text TEXT, created REAL);
         INSERT INTO memories(kind, text, created) VALUES('person', 'Ada Lovelace leads math.', 1700000000);
         CREATE TABLE sessions(id INTEGER PRIMARY KEY, ended REAL, summary TEXT);
         INSERT INTO sessions(ended, summary) VALUES(1700000300, 'Reviewed proofs.');",
    )?;
    drop(conn);

    let memory = Memory::new(dir.path());
    assert_eq!(memory.core(), "- Profile top\n- shared line\n- Line A");
    assert!(
        memory
            .all_notes()
            .iter()
            .any(|n| n.id.starts_with("people/"))
    );
    assert!(
        memory
            .recent_sessions(5)
            .iter()
            .any(|s| s.contains("Reviewed proofs."))
    );

    assert!(memory.add(
        "fact",
        "Rust gitoxide writes standard repos.",
        Some("Gitoxide repo"),
        false
    ));
    let commits = memory.recent_commits(5);
    assert!(commits.len() >= 2);
    assert_eq!(
        commits.last().map(|c| c.message.as_str()),
        Some("chore(memory): migrate legacy memory store")
    );

    if let Ok(fsck) = Command::new("git")
        .args(["fsck", "--full", "--strict"])
        .current_dir(memory.root())
        .output()
    {
        assert!(
            fsck.status.success(),
            "git fsck failed: {}",
            String::from_utf8_lossy(&fsck.stderr)
        );
        let status = Command::new("git")
            .args(["status", "--porcelain"])
            .current_dir(memory.root())
            .output()?;
        assert!(
            status.stdout.is_empty(),
            "dirty working tree: {}",
            String::from_utf8_lossy(&status.stdout)
        );
        let log = Command::new("git")
            .args(["log", "--format=%an|%ae|%s"])
            .current_dir(memory.root())
            .output()?;
        let log_text = String::from_utf8_lossy(&log.stdout);
        assert!(
            log_text.contains("Friday|friday@local|chore(memory): migrate legacy memory store")
        );
        assert!(log_text.contains("Friday|friday@local|feat(memory): remember Gitoxide repo"));
    }
    Ok(())
}
