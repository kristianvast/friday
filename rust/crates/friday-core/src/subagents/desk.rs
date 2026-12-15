use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};

use crate::log::Log;
use crate::settings::Settings;

use super::desk_locate::{dev_bin_script, installed_location, omo_installed, open_link};
use super::desk_parse::{
    first_non_empty_snippet, parse_agents_map, parse_check_progress, parse_drop_project,
    parse_messages,
};
use super::types::{
    AgentTurn, CheckProgress, CommandOutput, CommandRunner, DropProject, LaunchOutcome,
};

pub const DEFAULT_CHECK_INTERVAL: Duration = Duration::from_millis(1500);
pub const DEFAULT_DONE_DELAY: Duration = Duration::from_secs(1);
pub const DEFAULT_READY_POLL: Duration = Duration::from_millis(500);
pub const ENDED_STATUSES: &[&str] = &[
    "completed",
    "failed",
    "interrupted",
    "cancelled",
    "rolled_back",
];

#[derive(Debug, Clone)]
pub struct FridayAgents {
    pub command: Vec<String>,
    pub launch: Vec<String>,
    pub env: BTreeMap<String, String>,
    pub runner: Arc<dyn CommandRunner>,
    pub ready_poll: Duration,
    pub ready_attempts: usize,
}

impl FridayAgents {
    pub fn with_runner(
        command: Vec<String>,
        launch: Vec<String>,
        runner: Arc<dyn CommandRunner>,
    ) -> Self {
        Self {
            command,
            launch,
            env: BTreeMap::new(),
            runner,
            ready_poll: DEFAULT_READY_POLL,
            ready_attempts: 180,
        }
    }

    pub fn is_installed() -> bool {
        installed_location().is_some()
    }

    pub fn is_available(settings: &Settings) -> bool {
        Self::is_installed() || dev_bin_script(settings).is_some()
    }

    pub fn omo_installed() -> bool {
        omo_installed()
    }

    pub fn configured(settings: &Settings) -> Option<Self> {
        super::desk_locate::configured_desk(settings)
    }

    pub fn open_thread_link(link: &str) -> Result<(), String> {
        open_link(link)
    }

    pub async fn cli(&self, arguments: &[String], timeout: Duration) -> CommandOutput {
        let Some((program, prefix)) = self.command.split_first() else {
            return CommandOutput {
                succeeded: false,
                status: -1,
                stdout: String::new(),
                stderr: "Friday Agents Chat is not installed.".to_owned(),
            };
        };
        let mut full = Vec::with_capacity(prefix.len() + arguments.len());
        full.extend_from_slice(prefix);
        full.extend_from_slice(arguments);
        self.runner.run(program, &full, &self.env, timeout).await
    }

    pub async fn thread(&self, arguments: &[String], timeout: Duration) -> CommandOutput {
        let mut full = Vec::with_capacity(arguments.len() + 1);
        full.push("thread".to_owned());
        full.extend_from_slice(arguments);
        self.cli(&full, timeout).await
    }

    pub async fn projects(&self) -> Result<Vec<DropProject>, String> {
        let args = ["project", "list", "--json"].map(str::to_owned);
        let result = self.cli(&args, Duration::from_secs(30)).await;
        let parsed = serde_json::from_str::<Value>(&result.stdout).ok();
        let Some(rows) = parsed
            .as_ref()
            .and_then(Value::as_array)
            .filter(|_| result.succeeded)
        else {
            let snippet = first_non_empty_snippet(&result.stderr, &result.stdout, 300);
            Log::write(&format!("desk: project list failed: {snippet}"));
            return Err(if snippet.is_empty() {
                format!("Friday Chat project list exited with status {}.", result.status)
            } else {
                snippet
            });
        };
        Ok(rows.iter().filter_map(parse_drop_project).collect())
    }

    pub fn server_down(result: &CommandOutput) -> bool {
        !result.succeeded
            && (result.stderr.contains("No running") || result.stdout.contains("No running"))
    }

    pub fn launch_app(&self, extra_args: &[String]) -> bool {
        let Some((program, base_args)) = self.launch.split_first() else {
            return false;
        };
        let mut args = Vec::with_capacity(base_args.len() + extra_args.len());
        args.extend_from_slice(base_args);
        args.extend_from_slice(extra_args);
        let mut launch_env = self.env.clone();
        launch_env.remove("ELECTRON_RUN_AS_NODE");
        self.runner.spawn_detached(program, &args, &launch_env)
    }

    pub async fn ready(&self) -> bool {
        let list = self
            .thread(
                &["list".to_owned(), "--json".to_owned()],
                Duration::from_secs(60),
            )
            .await;
        if !Self::server_down(&list) {
            return true;
        }
        Log::write("subagents: starting Friday Agents Chat");
        if !self.launch_app(&[]) {
            return false;
        }
        for _ in 0..self.ready_attempts {
            if !self.ready_poll.is_zero() {
                tokio::time::sleep(self.ready_poll).await;
            }
            if self
                .providers()
                .await
                .iter()
                .any(|r| r.get("ready").and_then(Value::as_bool) == Some(true))
            {
                return true;
            }
        }
        false
    }

    async fn providers(&self) -> Vec<Value> {
        let result = self
            .thread(
                &["providers".to_owned(), "--json".to_owned()],
                Duration::from_secs(60),
            )
            .await;
        serde_json::from_str::<Value>(&result.stdout)
            .ok()
            .and_then(|v| v.as_array().cloned())
            .unwrap_or_default()
    }

    pub async fn agents(&self) -> BTreeMap<String, String> {
        parse_agents_map(&self.providers().await)
    }

    pub async fn launch(&self, arguments: &[String]) -> LaunchOutcome {
        let mut with_json = arguments.to_vec();
        with_json.push("--json".to_owned());
        let mut result = self.thread(&with_json, Duration::from_secs(60)).await;
        if arguments.first().map(String::as_str) == Some("start")
            && !result.succeeded
            && (result.stderr.contains("project matches")
                || result.stdout.contains("project matches"))
            && let Some(folder) = arguments.get(1)
        {
            let _ = self
                .cli(
                    &["project".to_owned(), "add".to_owned(), folder.clone()],
                    Duration::from_secs(60),
                )
                .await;
            result = self.thread(&with_json, Duration::from_secs(60)).await;
        }
        let parsed = serde_json::from_str::<Value>(&result.stdout).ok();
        if !result.succeeded || parsed.is_none() {
            let snippet = first_non_empty_snippet(&result.stderr, &result.stdout, 600);
            let error = if snippet.is_empty() {
                "Friday Agents Chat gave no answer.".to_owned()
            } else {
                snippet
            };
            return LaunchOutcome {
                error,
                ..LaunchOutcome::default()
            };
        }
        let json = parsed.unwrap_or_else(|| json!({}));
        LaunchOutcome {
            thread_id: json
                .get("threadId")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            run_id: json
                .get("runId")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            error: String::new(),
        }
    }

    pub async fn check(&self, thread_id: &str) -> CheckProgress {
        let args = ["show", thread_id, "--messages", "3", "--json"].map(str::to_owned);
        let result = self.thread(&args, Duration::from_secs(15)).await;
        let parsed = serde_json::from_str::<Value>(&result.stdout).ok();
        let Some(json) = parsed.as_ref().filter(|v| v.get("thread").is_some()) else {
            if Self::server_down(&result) {
                return CheckProgress {
                    turn: Some(AgentTurn::simple(
                        "failed",
                        "",
                        "Friday Agents Chat closed while this was running. Open it to see the thread.",
                    )),
                    closed: true,
                    ..CheckProgress::default()
                };
            }
            return CheckProgress::default();
        };
        parse_check_progress(json)
    }

    pub async fn read_state(&self, thread_id: &str) -> Option<(bool, bool)> {
        let args = ["show", thread_id, "--messages", "0", "--json"].map(str::to_owned);
        let result = self.thread(&args, Duration::from_secs(15)).await;
        let json = serde_json::from_str::<Value>(&result.stdout).ok()?;
        let thread = json.get("thread")?;
        let unread = thread.get("unread").and_then(Value::as_bool)?;
        let archived = thread
            .get("archived")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        Some((unread, archived))
    }

    pub async fn messages(&self, thread_id: &str, limit: usize) -> Option<Vec<Value>> {
        let lim = limit.to_string();
        let args = ["show", thread_id, "--messages", &lim, "--json"].map(str::to_owned);
        let result = self.thread(&args, Duration::from_secs(15)).await;
        let json = serde_json::from_str::<Value>(&result.stdout).ok()?;
        parse_messages(&json)
    }
}
