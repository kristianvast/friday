use std::collections::BTreeSet;

use friday_setup::prompts::{FridayContext, LanguageConfig, friday, onboarding_tour};
use friday_setup::tools::{DeclarationOptions, declarations};
use tokio::time::Instant;

use crate::settings::SpeechEngine;
use crate::voice::{LiveOptions, VoiceInput};

use super::actor::AgentActor;
use super::ports::SPEECH_LEVEL;
use super::talk_key::{PENDING_AUDIO_LIMIT, WAKE_PREROLL};
use super::tools::{ToolHandlerKind, ToolRegistry};
use super::types::{
    AgentPhase, PASSIVE_RECALL_START_LIMIT, PASSIVE_RECALL_TURN_LIMIT, SPEECH_FRAME_QUIET_GAP,
};

impl AgentActor {
    pub(super) fn start(&mut self) {
        if self.session.is_some() {
            return;
        }
        if let Err(reason) = self.deps.session_factory.can_talk() {
            self.fail_sync(&reason);
            return;
        }
        self.error_reset_at = None;
        self.state.caption.clear();
        self.state.error_text.clear();
        self.state.action_text.clear();
        self.state.phase = if self.rt.key.key_held {
            AgentPhase::Listening
        } else {
            AgentPhase::Connecting
        };
        self.rt.end_requested = false;
        self.rt.key.reset_for_session();
        self.rt.cut_off = false;
        self.deps.audio.stop_wake();
        self.rt.recent_audio.clear();
        self.rt.noise_turns = 0;
        self.rt.web_search_queries.clear();
        self.rt.tools_run.clear();
        self.last_activity_at = Instant::now();
        self.rt.recalled_ids.clear();
        self.idle_interval.reset();

        let instruction = self.build_instruction();
        let declarations = self.build_declarations();
        let mut options =
            LiveOptions::from_settings(&self.deps.settings, instruction, declarations);
        options.holds_turns = self.rt.key.holds_turns();
        self.session = Some(self.deps.session_factory.open(options));

        if !self.config.headless && !self.rt.audio_started {
            self.rt.audio_started = true;
            match self.deps.audio.start_capture() {
                Ok(()) => self.rt.mic.running_since = Some(Instant::now()),
                Err(err) => {
                    self.rt.audio_started = false;
                    self.fail_sync(&err);
                    return;
                }
            }
        }
        self.publish_state();
    }

    fn build_instruction(&mut self) -> String {
        let mut recalled = String::new();
        if !self.config.headless
            && let Some(cue) = self.deps.screen.front_window_cue()
            && !cue.trim().is_empty()
        {
            let hit = self.deps.memory.passive_recall(
                &cue,
                &mut self.rt.recalled_ids,
                PASSIVE_RECALL_START_LIMIT,
                None,
            );
            if !hit.is_empty() {
                recalled = format!("\n\n{hit}");
            }
        }
        let core = self.deps.memory.core();
        let sessions = self.deps.memory.recent_sessions(3);
        let session_refs: Vec<&str> = sessions.iter().map(String::as_str).collect();
        let procedures = self.deps.memory.procedures(8);
        let proc_refs: Vec<&str> = procedures.iter().map(|item| item.text.as_str()).collect();
        let plugin_block = self
            .deps
            .plugins
            .as_ref()
            .map(|p| p.instruction_block())
            .unwrap_or_default();
        let skill_refs: Vec<&str> = (!plugin_block.is_empty())
            .then_some(plugin_block.as_str())
            .into_iter()
            .collect();
        let app_lang = self.deps.settings.app_language();
        let date = chrono::Local::now()
            .format("%A, %Y-%m-%d %H:%M")
            .to_string();
        let base = friday(&FridayContext {
            platform: self.config.platform,
            chat: false,
            language: LanguageConfig {
                app_language_code: &app_lang,
                app_language_name: None,
                spoken_language_name: None,
            },
            core: &core,
            recent_sessions: &session_refs,
            procedures: &proc_refs,
            date: &date,
            screens: "",
            skill_blocks: &skill_refs,
        });
        let coaching = self
            .config
            .onboarding_note
            .as_deref()
            .filter(|n| !n.is_empty())
            .map(onboarding_tour)
            .unwrap_or_default();
        format!("{base}{recalled}{coaching}")
    }

    fn build_declarations(&self) -> Vec<serde_json::Value> {
        let extra = self
            .deps
            .plugins
            .as_ref()
            .map(|p| p.declarations(true))
            .unwrap_or_default();
        let narrated_set = self.narrated_plugins();
        let narrated_refs: Vec<&str> = narrated_set.iter().map(String::as_str).collect();
        let mut tools = declarations(&DeclarationOptions {
            platform: self.config.platform,
            live: true,
            agents_addon: self.config.agents_addon,
            omo_installed: self.config.omo_installed,
            extra_tools: &extra,
            narrated: &narrated_refs,
        });
        tools.retain(|tool| {
            let name = tool.get("name").and_then(serde_json::Value::as_str);
            !matches!(
                name.and_then(ToolRegistry::lookup),
                Some(ToolHandlerKind::Later(_))
            )
        });
        tools
    }

    pub(super) fn narrated_plugins(&self) -> BTreeSet<String> {
        self.deps
            .plugins
            .as_ref()
            .map(|p| p.narrated())
            .unwrap_or_default()
    }

    pub(super) fn say(&mut self, text: &str) {
        if let Some(svc) = &self.deps.services {
            svc.note_user_turn();
        }
        self.rt.heard.push_str(text);
        let now = Instant::now();
        self.rt.last_input_at = Some(now);
        self.last_activity_at = now;
        self.state.phase = AgentPhase::Thinking;
        self.publish_state();
        self.send_screen();
        let recalled = self.deps.memory.passive_recall(
            text,
            &mut self.rt.recalled_ids,
            PASSIVE_RECALL_TURN_LIMIT,
            None,
        );
        if !recalled.is_empty() {
            self.send_session(VoiceInput::Context(recalled));
        }
        self.send_session(VoiceInput::Text(text.to_owned()));
    }

    pub(super) fn notify(&mut self, note: String) {
        if self.session.is_none() {
            return;
        }
        self.rt.pending_notes.push(note);
        if !self.rt.replying && self.rt.tool_work.is_none() {
            self.flush_notes();
        }
    }

    pub(super) fn flush_notes(&mut self) {
        if self.rt.pending_notes.is_empty() {
            return;
        }
        let notes = std::mem::take(&mut self.rt.pending_notes).join("\n");
        self.send_session(VoiceInput::Text(format!(
            "[App] {notes}\nTell the user in one short sentence."
        )));
    }

    pub(super) fn hear(&mut self, pcm: Vec<u8>, level: f32) -> bool {
        if self.session.is_none() || !self.rt.key.mic_open() {
            self.rt.recent_audio.extend_from_slice(&pcm);
            if self.rt.recent_audio.len() > WAKE_PREROLL {
                let excess = self.rt.recent_audio.len().saturating_sub(WAKE_PREROLL);
                self.rt.recent_audio.drain(..excess);
            }
            return false;
        }
        self.stream(pcm, level);
        true
    }

    pub(super) fn stream(&mut self, pcm: Vec<u8>, level: f32) {
        if self.session.is_none() {
            return;
        }
        let now = Instant::now();
        if level > SPEECH_LEVEL {
            let stale = self
                .rt
                .last_input_at
                .is_none_or(|prev| now.saturating_duration_since(prev) > SPEECH_FRAME_QUIET_GAP);
            if stale {
                self.send_screen();
            }
            self.rt.last_input_at = Some(now);
        }
        if self.speaking_aloud()
            && !self.rt.key.key_held
            && self.config.speech_engine == SpeechEngine::Parakeet
        {
            self.hold_while_speaking(&pcm);
            return;
        }
        if !self.session.as_ref().is_some_and(|s| s.is_ready()) {
            self.rt.key.pending_audio.extend_from_slice(&pcm);
            if self.rt.key.pending_audio.len() > PENDING_AUDIO_LIMIT {
                let excess = self
                    .rt
                    .key
                    .pending_audio
                    .len()
                    .saturating_sub(PENDING_AUDIO_LIMIT);
                self.rt.key.pending_audio.drain(..excess);
            }
            return;
        }
        self.flush_pending_audio();
        self.send_session(VoiceInput::Audio(pcm));
    }
}
