mod discovery;
pub mod store;
pub mod turns;

use std::sync::Arc;

use serde_json::Value;

use crate::account::BrowserOpener;
use crate::agent_bridge::types::SubagentBridgeHooks;
use crate::agent_bridge::{AgentBridge, AgentBridgeConfig};
use crate::calendar::GoogleCalendar;
use crate::github::GitHub;
use crate::home::FridayHome;
use crate::secrets::Secrets;
use crate::settings::Settings;
use crate::subagents::{HandOffInput, Subagents};

pub use store::{ConnectionPhase, ConnectionStatus, ConnectionsStore, McpServer};
pub use turns::{UnavailableBrowserOpener, UserTurns, plain_text_from_html, rfc3986_encode};

#[derive(Debug)]
pub struct ConnectedServices {
    pub secrets: Arc<Secrets>,
    pub turns: Arc<UserTurns>,
    pub store: Arc<ConnectionsStore>,
    pub calendar: Arc<GoogleCalendar>,
    pub github: Arc<GitHub>,
    pub bridge: Arc<AgentBridge>,
    pub subagents: Option<Arc<Subagents>>,
}

impl ConnectedServices {
    pub fn new(
        home: FridayHome,
        settings: Arc<Settings>,
        browser: Option<Arc<dyn BrowserOpener>>,
    ) -> Self {
        let secrets = Arc::new(Secrets::for_home(&home, false));
        let turns = Arc::new(UserTurns::new());
        let store = Arc::new(ConnectionsStore::for_home(&home, dirs::home_dir()));
        let calendar = Arc::new(GoogleCalendar::new(
            Arc::clone(&secrets),
            Arc::clone(&turns),
            browser.clone(),
        ));
        let github = Arc::new(GitHub::new(
            Arc::clone(&secrets),
            Arc::clone(&turns),
            browser,
        ));
        let subagents = Arc::new(Subagents::for_home(&home, Arc::clone(&settings)));
        let mut bridge_cfg = AgentBridgeConfig::new(home, settings);
        let hooks: Arc<dyn SubagentBridgeHooks> =
            Arc::clone(&subagents) as Arc<dyn SubagentBridgeHooks>;
        bridge_cfg.subagents = Some(hooks);
        let bridge = Arc::new(AgentBridge::new(bridge_cfg));
        Self {
            secrets,
            turns,
            store,
            calendar,
            github,
            bridge,
            subagents: Some(subagents),
        }
    }

    pub fn with_parts(
        secrets: Arc<Secrets>,
        turns: Arc<UserTurns>,
        store: Arc<ConnectionsStore>,
        calendar: Arc<GoogleCalendar>,
        github: Arc<GitHub>,
        bridge: Arc<AgentBridge>,
    ) -> Self {
        Self {
            secrets,
            turns,
            store,
            calendar,
            github,
            bridge,
            subagents: None,
        }
    }

    #[must_use]
    pub fn with_subagents(mut self, subagents: Arc<Subagents>) -> Self {
        self.subagents = Some(subagents);
        self
    }

    pub fn note_user_turn(&self) {
        self.turns.heard();
    }

    pub async fn dispatch_tool(&self, name: &str, args: &Value) -> Option<Value> {
        match name {
            "calendar_event" => Some(self.calendar.book(args).await),
            "calendar_day" => Some(self.calendar.open_day_tool(args)),
            "calendar_find" | "calendar_change" | "calendar_delete" | "calendar_connect" => {
                Some(self.calendar.run(name, args).await)
            }
            "github_inbox" | "github_my_work" | "github_search" | "github_read"
            | "github_comment" | "github_connect" => Some(self.github.run(name, args).await),
            "ask_question"
            | "agent_list_sessions"
            | "agent_read_context"
            | "agent_send_prompt"
            | "agent_stop"
            | "agent_answer_question" => self.bridge.run_tool(name, args).await,
            "list_projects" => {
                let sa = self.subagents.as_ref()?;
                Some(sa.list_projects_tool().await)
            }
            "hand_off_task" => {
                let sa = self.subagents.as_ref()?;
                let text = |k: &str| args.get(k).and_then(Value::as_str).unwrap_or("").to_owned();
                let paths = args
                    .get("files")
                    .and_then(Value::as_array)
                    .map(|arr| {
                        arr.iter()
                            .filter_map(Value::as_str)
                            .map(str::to_owned)
                            .collect()
                    })
                    .unwrap_or_default();
                Some(
                    sa.hand_off(HandOffInput {
                        goal: text("goal"),
                        folder: text("folder"),
                        agent: text("agent"),
                        casual: text("kind") == "casual",
                        runner: None,
                        new_project: text("new_project"),
                        screenshot: args
                            .get("screenshot")
                            .and_then(Value::as_bool)
                            .unwrap_or(false),
                        paths,
                        finder_selection: args
                            .get("finder_selection")
                            .and_then(Value::as_bool)
                            .unwrap_or(false),
                        draft: args.get("draft").and_then(Value::as_bool).unwrap_or(false),
                    })
                    .await,
                )
            }
            "list_agent_threads" => {
                let sa = self.subagents.as_ref()?;
                let kind = args.get("kind").and_then(Value::as_str).unwrap_or("");
                Some(sa.agent_threads(kind).await)
            }
            "open_agent_thread" => {
                let sa = self.subagents.as_ref()?;
                let id = args.get("id").and_then(Value::as_str).unwrap_or("");
                Some(sa.open_agent_thread(id))
            }
            "friday_agents_tasks" => {
                let sa = self.subagents.as_ref()?;
                let id = args.get("id").and_then(Value::as_str).unwrap_or("");
                let input = if id.is_empty() {
                    serde_json::json!({ "op": "tasks" })
                } else {
                    serde_json::json!({ "op": "read", "id": id, "limit": 8 })
                };
                Some(sa.serve(&input).await)
            }
            "friday_agents_reply" => {
                let sa = self.subagents.as_ref()?;
                let id = args.get("id").and_then(Value::as_str).unwrap_or("");
                let text = args.get("text").and_then(Value::as_str).unwrap_or("");
                let input = serde_json::json!({ "op": "reply", "id": id, "text": text });
                Some(sa.serve(&input).await)
            }
            "friday_agents_answer" => {
                let sa = self.subagents.as_ref()?;
                let id = args.get("id").and_then(Value::as_str).unwrap_or("");
                let answers = args
                    .get("answers")
                    .cloned()
                    .unwrap_or_else(|| Value::Array(Vec::new()));
                let input = serde_json::json!({ "op": "answer", "id": id, "answers": answers });
                Some(sa.serve(&input).await)
            }
            _ => None,
        }
    }
}
