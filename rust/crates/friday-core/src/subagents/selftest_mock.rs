use std::collections::BTreeMap;
use std::fmt;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use serde_json::json;

use super::desk::FridayAgents;
use super::types::{
    CommandOutput, CommandRunner, ConsentPrompter, HeadObserver, HeadSnapshot, RunningAgentJob,
    SubagentFuture, SubagentSummarizer,
};

#[derive(Debug, Default)]
struct MockState {
    calls: Vec<String>,
    down: bool,
    added: bool,
    state: String,
    picked_path: String,
    fail_project_list: bool,
}

#[derive(Debug, Clone)]
pub struct MockDeskRunner {
    inner: Arc<Mutex<MockState>>,
}

impl MockDeskRunner {
    pub fn new(picked_path: String) -> Self {
        Self {
            inner: Arc::new(Mutex::new(MockState {
                picked_path,
                ..MockState::default()
            })),
        }
    }

    pub fn desk(&self) -> FridayAgents {
        let mut desk = FridayAgents::with_runner(
            vec!["mock-desk".to_owned()],
            vec!["mock-desk".to_owned(), "launch".to_owned()],
            Arc::new(self.clone()),
        );
        desk.ready_poll = Duration::ZERO;
        desk.ready_attempts = 5;
        desk
    }

    pub fn calls(&self) -> String {
        self.lock().calls.join("\n")
    }
    pub fn clear_calls(&self) {
        self.lock().calls.clear();
    }
    pub fn set_down(&self, down: bool) {
        self.lock().down = down;
    }
    pub fn set_added(&self, added: bool) {
        self.lock().added = added;
    }
    pub fn set_state(&self, state: &str) {
        state.clone_into(&mut self.lock().state);
    }
    pub fn set_fail_project_list(&self, fail: bool) {
        self.lock().fail_project_list = fail;
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, MockState> {
        self.inner.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn handle(&self, args: &[String]) -> CommandOutput {
        let mut st = self.lock();
        let a0 = args.first().map_or("", String::as_str);
        let a1 = args.get(1).map_or("", String::as_str);
        if a0 == "project" && a1 == "list" {
            if st.fail_project_list {
                return err_out("Unknown subcommand \"list\" for \"t3 project\"");
            }
            return ok_out(json!([{"id":"p1","title":"Picked","workspaceRoot":st.picked_path,"faviconPath":null,"projectIcon":null,"monogram":{"text":"PI","color":"teal"}}]).to_string());
        }
        if a0 == "project" {
            st.calls.push(args.join(" "));
            if a1 == "add" {
                st.added = true;
            }
            return ok_out(String::new());
        }
        if st.down {
            return err_out("No running T3 Code server uses /tmp/home. Start T3 Code, then retry.");
        }
        st.calls.push(args.join(" "));
        match a1 {
            "list" => ok_out("[]".to_owned()),
            "providers" => ok_out(
                r#"[{"providerInstanceId":"omo","defaultModel":null,"ready":true},{"providerInstanceId":"pi","defaultModel":"auto","ready":false},{"providerInstanceId":"casual","defaultModel":"default","ready":true}]"#.to_owned(),
            ),
            "start" => {
                if !st.added {
                    let folder = args.get(2).map_or("", String::as_str);
                    return err_out(&format!("No T3 Code project matches '{folder}'. Pass a project id or a path inside a project."));
                }
                if st.state != "ready_result" {
                    "asked".clone_into(&mut st.state);
                }
                ok_out(r#"{"threadId":"t1","runId":"r1"}"#.to_owned())
            }
            "answer" => {
                "answering".clone_into(&mut st.state);
                ok_out(r#"{"threadId":"t1","requestId":"req-1","runId":null}"#.to_owned())
            }
            "send" => {
                "failed".clone_into(&mut st.state);
                ok_out(r#"{"runId":"r3","delivery":"sent"}"#.to_owned())
            }
            "read" => ok_out(r#"{"ok":true}"#.to_owned()),
            "show" => {
                if st.state == "answering" {
                    "answered".clone_into(&mut st.state);
                }
                ok_out(show_payload(&st.state))
            }
            _ => ok_out("{}".to_owned()),
        }
    }
}

impl CommandRunner for MockDeskRunner {
    fn run<'a>(
        &'a self,
        _program: &'a str,
        args: &'a [String],
        _env: &'a BTreeMap<String, String>,
        _timeout: Duration,
    ) -> SubagentFuture<'a, CommandOutput> {
        let args = args.to_vec();
        Box::pin(async move { self.handle(&args) })
    }

    fn spawn_detached(
        &self,
        _program: &str,
        args: &[String],
        _env: &BTreeMap<String, String>,
    ) -> bool {
        let mut st = self.lock();
        if args.first().map(String::as_str) == Some("launch") {
            st.calls.push(args.join(" "));
            st.down = false;
        }
        true
    }
}

fn show_payload(state: &str) -> String {
    match state {
        "asked" | "answering" => r#"{"thread":{"threadId":"t1","status":"waiting","latestRunId":"r1","pendingRequestCount":1},"messages":[],"error":null,"pendingRequests":[{"requestId":"req-1","kind":"user_input","questions":[{"id":"q1","header":"Fix","question":"Which fix?","multiSelect":false,"options":[{"label":"Visible only","description":"a"},{"label":"Cache","description":"b"}]}]}]}"#.to_owned(),
        "answered" => r#"{"thread":{"threadId":"t1","status":"completed","latestRunId":"r2","pendingRequestCount":0},"messages":[{"role":"user","runId":"r2","text":"Cache"},{"role":"assistant","runId":"r2","text":"Fixed the scroll. Tests pass."}],"error":null,"pendingRequests":[]}"#.to_owned(),
        "ready_result" => r#"{"thread":{"threadId":"t1","status":"completed","latestRunId":"r1","pendingRequestCount":0},"messages":[{"role":"assistant","runId":"r1","text":"READY"}],"error":null,"pendingRequests":[]}"#.to_owned(),
        "running" => r#"{"thread":{"threadId":"t1","status":"running","latestRunId":"r2","pendingRequestCount":0},"messages":[],"error":null,"pendingRequests":[]}"#.to_owned(),
        "unread" => r#"{"thread":{"threadId":"t1","status":"completed","latestRunId":"r2","pendingRequestCount":0,"unread":true,"archived":false},"messages":[],"error":null,"pendingRequests":[]}"#.to_owned(),
        "failed" => r#"{"thread":{"threadId":"t1","status":"failed","latestRunId":"r3","pendingRequestCount":0},"messages":[],"error":"Provider is signed out.","pendingRequests":[]}"#.to_owned(),
        _ => "{}".to_owned(),
    }
}

fn ok_out(stdout: String) -> CommandOutput {
    CommandOutput {
        succeeded: true,
        status: 0,
        stdout,
        stderr: String::new(),
    }
}

fn err_out(stderr: &str) -> CommandOutput {
    CommandOutput {
        succeeded: false,
        status: 1,
        stdout: String::new(),
        stderr: stderr.to_owned(),
    }
}

pub struct ScriptedSummarizer {
    pub shown_before: Arc<Mutex<Vec<bool>>>,
    pub check_shown: Arc<dyn Fn() -> bool + Send + Sync>,
}

impl fmt::Debug for ScriptedSummarizer {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ScriptedSummarizer").finish_non_exhaustive()
    }
}

impl SubagentSummarizer for ScriptedSummarizer {
    fn summarize<'a>(&'a self, prompt: &'a str) -> SubagentFuture<'a, Option<String>> {
        let shown = (self.check_shown)();
        self.shown_before
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(shown);
        let tail = prompt
            .rsplit_once("What the agent sent:\n")
            .map_or("", |(_, t)| t);
        let out = format!("S: {tail}");
        Box::pin(async move { Some(out) })
    }
}

#[derive(Debug)]
pub struct FlagConsent {
    pub allowed: Arc<AtomicBool>,
}

impl ConsentPrompter for FlagConsent {
    fn ask<'a>(&'a self, _question: &'a str, _note: &'a str) -> SubagentFuture<'a, bool> {
        let ok = self.allowed.load(Ordering::Acquire);
        Box::pin(async move { ok })
    }
}

#[derive(Debug, Default)]
pub struct RecordingObserver {
    pub problems: Mutex<Vec<String>>,
}

impl HeadObserver for RecordingObserver {
    fn on_heads_changed(&self, _heads: Vec<HeadSnapshot>, _running: Vec<RunningAgentJob>) {}
    fn on_problem(&self, message: &str) {
        self.problems
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(message.to_owned());
    }
}
