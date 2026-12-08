use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use tokio::task::JoinHandle;

use crate::agent_bridge::types::{ConnectedSession, LiveProgress};
use crate::home::FridayHome;
use crate::settings::Settings;

use super::desk::{DEFAULT_CHECK_INTERVAL, DEFAULT_DONE_DELAY, FridayAgents};
use super::types::{
    ConsentPrompter, HeadObserver, HeadSnapshot, Job, PluginTurnRunner, RunningAgentJob,
    ScreenshotCapturer, Stage, SubagentSummarizer,
};

#[derive(Debug)]
pub(super) struct InnerState {
    pub(super) jobs: Vec<Job>,
    pub(super) heads: BTreeMap<String, HeadSnapshot>,
    pub(super) live_progress: BTreeMap<String, LiveProgress>,
    pub(super) working_sessions: Vec<ConnectedSession>,
    pub(super) running_agents: Vec<RunningAgentJob>,
    pub(super) thread_links: BTreeMap<String, String>,
    pub(super) marking: BTreeSet<String>,
    pub(super) work: Vec<JoinHandle<()>>,
    pub(super) desk_override: Option<FridayAgents>,
    pub(super) summarizer: Option<Arc<dyn SubagentSummarizer>>,
    pub(super) consent: Option<Arc<dyn ConsentPrompter>>,
    pub(super) turn_runner: Option<Arc<dyn PluginTurnRunner>>,
    pub(super) observer: Option<Arc<dyn HeadObserver>>,
    pub(super) screenshot: Option<Arc<dyn ScreenshotCapturer>>,
    pub(super) projects_root: PathBuf,
    pub(super) check_interval: Duration,
    pub(super) done_delay: Duration,
}

#[derive(Debug)]
pub struct Subagents {
    pub(super) file: PathBuf,
    pub(super) settings: Arc<Settings>,
    pub(super) state: Mutex<InnerState>,
}

impl Subagents {
    pub fn for_home(home: &FridayHome, settings: Arc<Settings>) -> Self {
        Self::new(home.path().join("subagents.json"), settings)
    }

    pub fn new(file: PathBuf, settings: Arc<Settings>) -> Self {
        let projects_root = dirs::home_dir()
            .unwrap_or_else(|| PathBuf::from("."))
            .join("projects");
        Self {
            file,
            settings,
            state: Mutex::new(InnerState {
                jobs: Vec::new(),
                heads: BTreeMap::new(),
                live_progress: BTreeMap::new(),
                working_sessions: Vec::new(),
                running_agents: Vec::new(),
                thread_links: BTreeMap::new(),
                marking: BTreeSet::new(),
                work: Vec::new(),
                desk_override: None,
                summarizer: None,
                consent: None,
                turn_runner: None,
                observer: None,
                screenshot: None,
                projects_root,
                check_interval: DEFAULT_CHECK_INTERVAL,
                done_delay: DEFAULT_DONE_DELAY,
            }),
        }
    }

    pub fn set_desk(&self, desk: Option<FridayAgents>) {
        self.lock().desk_override = desk;
    }

    pub fn set_summarizer(&self, summarizer: Option<Arc<dyn SubagentSummarizer>>) {
        self.lock().summarizer = summarizer;
    }

    pub fn set_consent(&self, consent: Option<Arc<dyn ConsentPrompter>>) {
        self.lock().consent = consent;
    }

    pub fn set_turn_runner(&self, runner: Option<Arc<dyn PluginTurnRunner>>) {
        self.lock().turn_runner = runner;
    }

    pub fn set_observer(&self, observer: Option<Arc<dyn HeadObserver>>) {
        self.lock().observer = observer;
    }

    pub fn set_screenshot(&self, screenshot: Option<Arc<dyn ScreenshotCapturer>>) {
        self.lock().screenshot = screenshot;
    }

    pub fn set_projects_root(&self, root: PathBuf) {
        self.lock().projects_root = root;
    }

    pub fn set_timing(&self, check_interval: Duration, done_delay: Duration) {
        let mut st = self.lock();
        st.check_interval = check_interval;
        st.done_delay = done_delay;
    }

    pub fn jobs(&self) -> Vec<Job> {
        self.lock().jobs.clone()
    }

    pub fn head(&self, id: &str) -> Option<HeadSnapshot> {
        self.lock().heads.get(id).cloned()
    }

    pub fn heads(&self) -> Vec<HeadSnapshot> {
        self.lock().heads.values().cloned().collect()
    }

    pub fn running_agents(&self) -> Vec<RunningAgentJob> {
        self.lock().running_agents.clone()
    }

    pub(super) fn lock(&self) -> std::sync::MutexGuard<'_, InnerState> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub(super) fn configured_desk(&self) -> Option<FridayAgents> {
        if let Some(desk) = self.lock().desk_override.clone() {
            return Some(desk);
        }
        FridayAgents::configured(&self.settings)
    }

    pub fn start(self: &Arc<Self>) {
        let loaded = fs::read(&self.file)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Vec<Job>>(&bytes).ok())
            .unwrap_or_default();
        let (working_ids, question_ids) = {
            let mut st = self.lock();
            st.jobs = loaded;
            for job in &mut st.jobs {
                if job.stage == Stage::Working {
                    if job.thread_id.is_empty() || job.runner.is_some() {
                        job.stage = Stage::Problem;
                        "Friday restarted while this was running. Open the thread in Friday Agents Chat to see where it is, or tell it what to do next."
                            .clone_into(&mut job.summary);
                    } else {
                        job.run_id = None;
                    }
                }
            }
            let w: Vec<String> = st
                .jobs
                .iter()
                .filter(|j| j.stage == Stage::Working)
                .map(|j| j.id.clone())
                .collect();
            let q: Vec<String> = st
                .jobs
                .iter()
                .filter(|j| j.stage == Stage::Question)
                .map(|j| j.id.clone())
                .collect();
            (w, q)
        };
        let ids: Vec<String> = self.jobs().into_iter().map(|j| j.id).collect();
        for id in ids {
            self.refresh_head(&id);
        }
        self.sync_zoo();
        if let Some(desk) = self.configured_desk() {
            for id in working_ids {
                self.spawn_watch(id, desk.clone());
            }
            for id in question_ids {
                self.spawn_follow(id, desk.clone());
            }
        }
    }

    pub(super) fn now_epoch_ms() -> u64 {
        u64::try_from(
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap_or_default()
                .as_millis(),
        )
        .unwrap_or(0)
    }
}
