use std::sync::{Arc, Mutex, PoisonError};

use friday_core::agent_bridge::types::{IslandPromptItem as CorePrompt, PromptKind as CoreKind};
use friday_core::log::Log;
use friday_core::subagents::{
    HeadObserver, HeadSnapshot, RunningAgentJob as CoreRunning, Subagents,
};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition};

use crate::app_state::types::{PromptOption, PromptQuestion};
use crate::app_state::{
    AgentPhase, AppState, AppStateStore, IslandPromptItem, PromptKind, RunningAgentJob,
};
use crate::bridge;
use crate::island;
use crate::island_heads::{HeadStack, ScreenRect, StackContext};

pub(crate) struct IslandHeadManager {
    app: AppHandle,
    stack: Mutex<HeadStack>,
    pub(crate) subagents: Arc<Subagents>,
}

impl std::fmt::Debug for IslandHeadManager {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("IslandHeadManager").finish_non_exhaustive()
    }
}

impl IslandHeadManager {
    pub(crate) fn new(app: AppHandle, subagents: &Arc<Subagents>) -> Arc<Self> {
        let mgr = Arc::new(Self {
            app,
            stack: Mutex::new(HeadStack::default()),
            subagents: Arc::clone(subagents),
        });
        subagents.set_observer(Some(Arc::clone(&mgr) as Arc<dyn HeadObserver>));
        mgr
    }

    fn stack_context(&self) -> StackContext {
        let placement = island::current_placement(&self.app);
        let visible = island::current_display(&self.app).map_or_else(
            || {
                self.app
                    .get_webview_window("island")
                    .and_then(|w| w.primary_monitor().ok().flatten())
                    .map_or(
                        ScreenRect {
                            x: 0.0,
                            y: 0.0,
                            width: 1440.0,
                            height: 900.0,
                        },
                        |m| ScreenRect {
                            x: f64::from(m.position().x),
                            y: f64::from(m.position().y),
                            width: f64::from(m.size().width),
                            height: f64::from(m.size().height),
                        },
                    )
            },
            |d| d.work,
        );
        StackContext {
            friday_edge: placement.edge,
            screen_id: placement.screen_id,
            visible,
            zoo_edge: None,
            zoo_frame: ScreenRect::default(),
            mouse: None,
        }
    }

    pub(crate) fn reposition_heads(&self) {
        let ctx = self.stack_context();
        let placements: Vec<(String, ScreenRect)> = {
            let mut stack = self.stack.lock().unwrap_or_else(PoisonError::into_inner);
            if stack.heads().is_empty() {
                return;
            }
            stack.restack(&ctx, None);
            stack
                .heads()
                .iter()
                .map(|e| (head_label(&e.id), e.frame))
                .collect()
        };
        let app = self.app.clone();
        let _scheduled = self.app.run_on_main_thread(move || {
            for (label, frame) in placements {
                if let Some(win) = app.get_webview_window(&label)
                    && let Err(err) = win.set_position(PhysicalPosition::new(frame.x, frame.y))
                {
                    Log::write(&format!(
                        "island_heads: failed to reposition {label}: {err}"
                    ));
                }
            }
        });
    }
}

impl HeadObserver for IslandHeadManager {
    fn on_heads_changed(&self, heads: Vec<HeadSnapshot>, running: Vec<CoreRunning>) {
        if let Some(store) = self.app.try_state::<AppStateStore>() {
            let ui_running: Vec<RunningAgentJob> = running
                .into_iter()
                .map(|r| RunningAgentJob {
                    id: r.id,
                    name: r.name,
                    agent: r.agent,
                    step: r.step,
                    latest_output: r.latest_output,
                    can_steer: r.can_steer,
                    step_index: u32::try_from(r.step_index).unwrap_or(u32::MAX),
                    total_steps: u32::try_from(r.total_steps).unwrap_or(u32::MAX),
                    progress: r.progress,
                    started_at: r.started_at_epoch_ms.to_string(),
                })
                .collect();
            let next = store.update(|s| s.running_agents = ui_running);
            bridge::emit_state(&self.app, &next);
        }

        let ctx = self.stack_context();
        let active_heads: Vec<&HeadSnapshot> =
            heads.iter().filter(|h| !h.prompts.is_empty()).collect();
        let active_ids: Vec<String> = active_heads.iter().map(|h| h.id.clone()).collect();

        let (removed_labels, placements) = {
            let mut stack = self.stack.lock().unwrap_or_else(PoisonError::into_inner);
            let stale: Vec<String> = stack
                .heads()
                .iter()
                .filter(|e| !active_ids.contains(&e.id))
                .map(|e| e.id.clone())
                .collect();
            for id in &stale {
                stack.leave_head(id, &ctx);
            }
            for head in &active_heads {
                stack.install_head(&head.id, &ctx);
            }
            let frames: Vec<(String, ScreenRect)> = stack
                .heads()
                .iter()
                .map(|e| (head_label(&e.id), e.frame))
                .collect();
            let removed: Vec<String> = stale.iter().map(|id| head_label(id)).collect();
            (removed, frames)
        };

        let states: Vec<(String, AppState)> = active_heads
            .into_iter()
            .map(|h| (head_label(&h.id), head_to_app_state(h)))
            .collect();

        let app = self.app.clone();
        if let Err(err) = self.app.run_on_main_thread(move || {
            for label in removed_labels {
                if let Some(win) = app.get_webview_window(&label)
                    && let Err(err) = win.close()
                {
                    Log::write(&format!("island_heads: failed to close {label}: {err}"));
                }
            }
            for (label, frame) in placements {
                let win = match app.get_webview_window(&label) {
                    Some(existing) => existing,
                    None => match island::open_head(&app, &label, frame) {
                        Ok(created) => created,
                        Err(err) => {
                            Log::write(&format!("island_heads: failed to open {label}: {err}"));
                            continue;
                        }
                    },
                };
                if let Err(err) = win.set_position(PhysicalPosition::new(frame.x, frame.y)) {
                    Log::write(&format!("island_heads: failed to position {label}: {err}"));
                }
            }
            for (label, state) in states {
                if let Err(err) = app.emit_to(&label, "app-state", &state) {
                    Log::write(&format!("island_heads: emit_to {label} failed: {err}"));
                }
            }
        }) {
            Log::write(&format!("island_heads: run_on_main_thread failed: {err}"));
        }
    }

    fn on_problem(&self, message: &str) {
        if let Some(store) = self.app.try_state::<AppStateStore>() {
            let next = store.update(|s| message.clone_into(&mut s.nudge));
            bridge::emit_state(&self.app, &next);
        }
    }
}

pub(crate) fn head_label(id: &str) -> String {
    let safe: String = id
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' {
                c
            } else {
                '-'
            }
        })
        .collect();
    format!("head-{safe}")
}

fn head_to_app_state(head: &HeadSnapshot) -> AppState {
    AppState {
        phase: if head.thinking {
            AgentPhase::Thinking
        } else {
            AgentPhase::Idle
        },
        can_leave_prompt_unread: head.can_leave_unread,
        prompts: head.prompts.iter().map(convert_prompt).collect(),
        ..AppState::default()
    }
}

fn convert_prompt(src: &CorePrompt) -> IslandPromptItem {
    IslandPromptItem {
        id: src.id.clone(),
        kind: match src.kind {
            CoreKind::AgentQuestion => PromptKind::AgentQuestion,
            CoreKind::AgentFinished => PromptKind::AgentFinished,
            CoreKind::FridayQuestion => PromptKind::FridayQuestion,
        },
        agent: src.agent.clone(),
        session_id: src.session_id.clone(),
        session_title: src.session_title.clone(),
        cwd: src.cwd.clone(),
        surface: src.surface.clone(),
        preview: src.preview.clone(),
        summary: src.summary.clone(),
        questions: src
            .questions
            .iter()
            .map(|q| PromptQuestion {
                id: q.id.clone(),
                header: q.header.clone(),
                question: q.question.clone(),
                options: q
                    .options
                    .iter()
                    .map(|o| PromptOption {
                        label: o.label.clone(),
                        description: o.description.clone(),
                    })
                    .collect(),
                multi_select: q.multi_select,
            })
            .collect(),
        created_at: String::new(),
    }
}
