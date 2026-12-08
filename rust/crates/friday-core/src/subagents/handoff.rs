use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};
use uuid::Uuid;

use crate::log::Log;

use super::context::title_from_goal;
use super::desk::FridayAgents;
use super::desk_locate::expand_tilde;
use super::desk_parse::resolve_choice;
use super::draft::{
    FINDER_SELECTION_UNAVAILABLE, append_attached_files, normalize_and_validate_paths,
};
use super::runner::Subagents;
use super::types::{HandOffInput, Job, Stage};

pub use super::draft::build_draft_url;

impl Subagents {
    pub async fn create_project(&self, name: &str) -> Result<String, String> {
        let name = name.trim();
        if name.is_empty() || name.contains('/') || name.contains('\\') || name.starts_with('.') {
            return Err(format!("{name} is not a folder name."));
        }
        let folder = self.lock().projects_root.join(name);
        if folder.exists() {
            return Err(format!("{} already exists.", folder.display()));
        }
        fs::create_dir_all(&folder)
            .map_err(|err| format!("Could not create {}: {err}", folder.display()))?;
        gix::init(&folder)
            .map_err(|err| format!("git init failed in {}: {err}", folder.display()))?;
        let folder_str = folder.to_string_lossy().into_owned();
        let Some(desk) = self.configured_desk() else {
            return Err("Friday Agents Chat is not installed.".to_owned());
        };
        let added = desk
            .cli(
                &["project".to_owned(), "add".to_owned(), folder_str.clone()],
                Duration::from_secs(60),
            )
            .await;
        if !added.succeeded {
            return Err(format!(
                "Friday Agents Chat did not add {folder_str}: {}",
                added.stderr.trim()
            ));
        }
        Log::write(&format!("subagents: created project {folder_str}"));
        Ok(folder_str)
    }

    async fn resolve_folder(&self, input: &HandOffInput) -> Result<String, String> {
        let mut folder = expand_tilde(&input.folder).to_string_lossy().into_owned();
        let new_project = input.new_project.trim();
        if !new_project.is_empty() {
            if input.runner.is_some() {
                return Err("A new project can only be started in Friday Agents Chat.".to_owned());
            }
            folder = self.create_project(new_project).await?;
        }
        if folder.is_empty() || !Path::new(&folder).is_dir() {
            return Err(format!(
                "No project folder at {folder}. Ask the user which project this is for."
            ));
        }
        Ok(folder)
    }

    pub async fn hand_off(self: &Arc<Self>, input: HandOffInput) -> Value {
        if input.finder_selection {
            return json!({ "error": FINDER_SELECTION_UNAVAILABLE });
        }
        let goal = input.goal.trim().to_owned();
        if goal.is_empty() {
            return json!({ "error": "Say what the job is." });
        }
        let named = input.agent.trim().to_lowercase();
        let agent = if input.casual || named == "casual" {
            "casual".to_owned()
        } else if named == "complex" {
            String::new()
        } else {
            named
        };
        let folder = match self.resolve_folder(&input).await {
            Ok(folder) => folder,
            Err(err) => return json!({ "error": err }),
        };
        let attached = match normalize_and_validate_paths(&input.paths) {
            Ok(paths) => paths,
            Err(err) => return json!({ "error": err }),
        };
        if input.draft && input.runner.is_none() {
            let attachments = self
                .with_optional_screenshot(&new_job_id(), input.screenshot, attached)
                .await;
            return self.open_draft(&goal, &folder, &agent, &attachments);
        }
        let has_desk_override = self.lock().desk_override.is_some();
        let desk = self.configured_desk();
        if input.runner.is_none() && !has_desk_override {
            if desk.is_none() {
                return json!({ "error": "Friday Agents Chat is not installed." });
            }
            if !FridayAgents::omo_installed() {
                return json!({
                    "error": "omo sub-agents are not installed. The user can install omo in the dashboard under Connections."
                });
            }
        }
        let choice = match resolve_choice(input.runner.is_some(), &agent, desk.as_ref()).await {
            Ok(c) => c,
            Err(err) => return json!({ "error": err }),
        };
        let job = build_job(&goal, &folder, &agent, input.runner.as_deref());
        let job_id = job.id.clone();
        let title = job.title.clone();
        let all_attached = self
            .with_optional_screenshot(&job_id, input.screenshot, attached)
            .await;
        self.lock().jobs.push(job);
        self.save_jobs();
        self.refresh_head(&job_id);
        self.sync_zoo();

        let launch_goal = append_attached_files(&goal, &all_attached);
        let mut arguments = [
            "start",
            &folder,
            &launch_goal,
            "--title",
            &title,
            "--generate-title",
        ]
        .map(str::to_owned)
        .to_vec();
        arguments.extend(choice);

        if input.runner.is_some() {
            self.run_job(job_id, arguments);
            return json!({
                "started": true,
                "message": "Running. A second Friday on the screen edge brings its questions and results."
            });
        }
        let Some(desk) = desk else {
            self.dismiss(&job_id);
            return json!({ "error": "Friday Agents Chat is not installed." });
        };
        let launched = desk.launch(&arguments).await;
        if !self.adopt(&job_id, &launched) {
            self.dismiss(&job_id);
            return json!({
                "error": format!("Friday Agents Chat did not start the thread: {}", launched.error)
            });
        }
        self.spawn_watch(job_id, desk);
        json!({
            "started": true,
            "message": "Running in Friday Agents Chat. A second Friday on the screen edge brings its questions and results."
        })
    }

    pub fn direct(
        self: &Arc<Self>,
        text: String,
        casual: bool,
        folder: Option<String>,
        from_phone: bool,
    ) {
        let me = Arc::clone(self);
        let handle = tokio::spawn(async move {
            if from_phone && !me.settings.relay_automatic() {
                let consent = me.lock().consent.clone();
                if let Some(prompter) = consent {
                    let question = format!("Your iPhone asks:\n{text}");
                    if !prompter
                        .ask(&question, "Runs as a Casual thread in Friday Agents Chat.")
                        .await
                    {
                        return;
                    }
                }
            }
            let target_folder = folder.unwrap_or_else(|| {
                dirs::home_dir()
                    .unwrap_or_else(|| PathBuf::from("."))
                    .to_string_lossy()
                    .into_owned()
            });
            let result = me
                .hand_off(HandOffInput {
                    goal: text,
                    folder: target_folder,
                    agent: if casual {
                        "casual".to_owned()
                    } else {
                        String::new()
                    },
                    casual,
                    ..HandOffInput::default()
                })
                .await;
            if let Some(err) = result.get("error").and_then(Value::as_str) {
                Log::write(&format!("subagents: direct message not started: {err}"));
            }
        });
        self.push_work(handle);
    }
}

fn new_job_id() -> String {
    let mut bytes = [0u8; 16];
    if getrandom::fill(&mut bytes).is_err() {
        let now = Subagents::now_epoch_ms().to_le_bytes();
        bytes[..8].copy_from_slice(&now);
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes).to_string().to_lowercase()
}

fn build_job(goal: &str, folder: &str, agent: &str, runner: Option<&str>) -> Job {
    Job {
        id: new_job_id(),
        title: title_from_goal(goal),
        agent: if agent.is_empty() {
            runner.unwrap_or("Friday Agents").to_owned()
        } else {
            agent.to_owned()
        },
        stage: Stage::Working,
        summary: String::new(),
        questions: Vec::new(),
        thread_id: String::new(),
        run_id: None,
        request_id: String::new(),
        approval: false,
        goal: goal.to_owned(),
        folder: folder.to_owned(),
        last_ask: goal.to_owned(),
        runner: runner.map(str::to_owned),
        read: None,
    }
}
