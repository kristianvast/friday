use serde_json::Value;

use crate::env::{DEFAULT_WAKE_PHRASE, DEFAULT_WRITER_EDIT_RULES, DEFAULT_WRITER_TAP_RULES};
use crate::error::CoreError;

use super::{Settings, SpeechEngine, WakeChange};

const VISION_DETAIL_KEYWORDS: &[&str] = &[
    "read", "error", "code", "text", "line", "click", "button", "small", "tiny", "number", "table",
    "email", "message", "diff", "log", "terminal", "url", "link", "type", "spell",
];

pub fn vision_max_width(request: &str) -> f64 {
    let lower = request.to_ascii_lowercase();
    if VISION_DETAIL_KEYWORDS.iter().any(|kw| lower.contains(kw)) {
        1024.0
    } else {
        768.0
    }
}

impl Settings {
    pub fn custom_gateway_url(&self) -> String {
        self.raw_string("gatewayURL").unwrap_or_default()
    }

    pub fn set_custom_gateway_url(&self, value: &str) -> Result<(), CoreError> {
        self.set_trimmed_optional("gatewayURL", value)
    }

    pub fn custom_context_url(&self) -> String {
        self.raw_string("contextURL").unwrap_or_default()
    }

    pub fn set_custom_context_url(&self, value: &str) -> Result<(), CoreError> {
        self.set_trimmed_optional("contextURL", value)
    }

    pub fn custom_test_flight_url(&self) -> String {
        self.raw_string("testFlightURL").unwrap_or_default()
    }

    pub fn set_custom_test_flight_url(&self, value: &str) -> Result<(), CoreError> {
        self.set_trimmed_optional("testFlightURL", value)
    }

    pub fn custom_update_url(&self) -> String {
        self.raw_string("updateURL").unwrap_or_default()
    }

    pub fn set_custom_update_url(&self, value: &str) -> Result<(), CoreError> {
        self.set_trimmed_optional("updateURL", value)
    }

    pub fn custom_firebase_api_key(&self) -> String {
        self.raw_string("firebaseAPIKey").unwrap_or_default()
    }

    pub fn set_custom_firebase_api_key(&self, value: &str) -> Result<(), CoreError> {
        self.set_trimmed_optional("firebaseAPIKey", value)
    }

    pub fn using_custom_gateway(&self) -> bool {
        !self.custom_gateway_url().is_empty()
    }

    pub fn voice(&self) -> String {
        self.raw_string("voice")
            .unwrap_or_else(|| "Aoede".to_owned())
    }

    pub fn set_voice(&self, value: &str) -> Result<(), CoreError> {
        self.set_value("voice", Some(Value::String(value.to_owned())))
    }

    pub fn app_language(&self) -> String {
        self.raw_string("appLanguage")
            .unwrap_or_else(|| "en".to_owned())
    }

    pub fn set_app_language(&self, value: &str) -> Result<(), CoreError> {
        let trimmed = value.trim();
        let stored = if trimmed.is_empty() { "en" } else { trimmed };
        self.set_value("appLanguage", Some(Value::String(stored.to_owned())))
    }

    pub fn voice_language(&self) -> String {
        self.raw_string("voiceLanguage")
            .unwrap_or_else(|| "auto".to_owned())
    }

    pub fn set_voice_language(&self, value: &str) -> Result<(), CoreError> {
        let trimmed = value.trim();
        let stored = if trimmed.is_empty() { "auto" } else { trimmed };
        self.set_value("voiceLanguage", Some(Value::String(stored.to_owned())))?;
        self.notify_wake(WakeChange::VoiceLanguage);
        Ok(())
    }

    pub fn spoken_language(&self) -> String {
        let voice_lang = self.voice_language();
        if voice_lang.eq_ignore_ascii_case("auto") {
            self.app_language()
        } else {
            voice_lang
        }
    }

    pub fn show_in_dock(&self) -> bool {
        self.raw_bool("showInDock").unwrap_or(false)
    }

    pub fn set_show_in_dock(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("showInDock", Some(Value::Bool(value)))
    }

    pub fn launch_at_login(&self) -> bool {
        self.raw_bool("launchAtLogin").unwrap_or(true)
    }

    pub fn set_launch_at_login(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("launchAtLogin", Some(Value::Bool(value)))
    }

    pub fn github_username(&self) -> String {
        self.raw_string("githubUsername").unwrap_or_default()
    }

    pub fn set_github_username(&self, value: &str) -> Result<(), CoreError> {
        let trimmed = value.trim().trim_matches('@');
        if trimmed.is_empty() {
            self.set_value("githubUsername", None)
        } else {
            self.set_value("githubUsername", Some(Value::String(trimmed.to_owned())))
        }
    }

    pub fn skipped_update_build(&self) -> i64 {
        self.raw_i64("skippedUpdateBuild").unwrap_or(0)
    }

    pub fn set_skipped_update_build(&self, value: i64) -> Result<(), CoreError> {
        self.set_value("skippedUpdateBuild", Some(Value::from(value)))
    }

    pub fn auto_update(&self) -> bool {
        self.raw_bool("autoUpdate").unwrap_or(true)
    }

    pub fn set_auto_update(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("autoUpdate", Some(Value::Bool(value)))
    }

    pub fn wake_word(&self) -> bool {
        self.raw_bool("wakeWord").unwrap_or(true)
    }

    pub fn set_wake_word(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("wakeWord", Some(Value::Bool(value)))?;
        self.notify_wake(WakeChange::WakeWord);
        Ok(())
    }

    pub fn meeting_notes(&self) -> bool {
        self.raw_bool("meetingNotes").unwrap_or(true)
    }

    pub fn set_meeting_notes(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("meetingNotes", Some(Value::Bool(value)))
    }

    pub fn relay_automatic(&self) -> bool {
        self.raw_bool("relayAutomatic").unwrap_or(false)
    }

    pub fn set_relay_automatic(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("relayAutomatic", Some(Value::Bool(value)))
    }

    pub fn agents_path(&self) -> String {
        self.raw_string("deskPath")
            .unwrap_or_else(|| "~/projects/friday-chat".to_owned())
    }

    pub fn set_agents_path(&self, value: &str) -> Result<(), CoreError> {
        self.set_value("deskPath", Some(Value::String(value.to_owned())))
    }

    pub fn agents_home(&self) -> String {
        self.raw_string("deskHome")
            .unwrap_or_else(|| "~/.friday-agents".to_owned())
    }

    pub fn set_agents_home(&self, value: &str) -> Result<(), CoreError> {
        self.set_value("deskHome", Some(Value::String(value.to_owned())))
    }

    pub fn agent_bridge_enabled(&self) -> bool {
        self.raw_bool("agentBridgeEnabled").unwrap_or(true)
    }

    pub fn set_agent_bridge_enabled(&self, value: bool) -> Result<(), CoreError> {
        self.set_value("agentBridgeEnabled", Some(Value::Bool(value)))
    }

    pub fn agent_idle_threshold_seconds(&self) -> f64 {
        self.raw_f64("agentIdleThresholdSeconds")
            .filter(|v| *v > 0.0)
            .unwrap_or(120.0)
    }

    pub fn set_agent_idle_threshold_seconds(&self, value: f64) -> Result<(), CoreError> {
        self.set_value("agentIdleThresholdSeconds", Some(Value::from(value)))
    }

    pub fn phone_fallback_seconds(&self) -> f64 {
        self.raw_f64("phoneFallbackSeconds")
            .filter(|v| *v > 0.0)
            .unwrap_or(45.0)
    }

    pub fn set_phone_fallback_seconds(&self, value: f64) -> Result<(), CoreError> {
        self.set_value("phoneFallbackSeconds", Some(Value::from(value)))
    }

    pub fn wake_phrase(&self) -> String {
        self.raw_string("wakePhrase")
            .unwrap_or_else(|| DEFAULT_WAKE_PHRASE.to_owned())
    }

    pub fn set_wake_phrase(&self, value: &str) -> Result<(), CoreError> {
        let trimmed = value.trim();
        let stored = if trimmed.is_empty() {
            DEFAULT_WAKE_PHRASE
        } else {
            trimmed
        };
        self.set_value("wakePhrase", Some(Value::String(stored.to_owned())))?;
        self.notify_wake(WakeChange::WakePhrase);
        Ok(())
    }

    pub fn writer_edit_rules(&self) -> String {
        self.raw_string("writerEditRules")
            .unwrap_or_else(|| DEFAULT_WRITER_EDIT_RULES.to_owned())
    }

    pub fn set_writer_edit_rules(&self, value: &str) -> Result<(), CoreError> {
        self.store_rules("writerEditRules", value, DEFAULT_WRITER_EDIT_RULES)
    }

    pub fn writer_tap_rules(&self) -> String {
        self.raw_string("writerTapRules")
            .unwrap_or_else(|| DEFAULT_WRITER_TAP_RULES.to_owned())
    }

    pub fn set_writer_tap_rules(&self, value: &str) -> Result<(), CoreError> {
        self.store_rules("writerTapRules", value, DEFAULT_WRITER_TAP_RULES)
    }

    pub fn speech_engine(&self) -> SpeechEngine {
        self.raw_string("speechEngine")
            .as_deref()
            .and_then(SpeechEngine::parse)
            .unwrap_or(SpeechEngine::Parakeet)
    }

    pub fn set_speech_engine(&self, engine: SpeechEngine) -> Result<(), CoreError> {
        self.set_value(
            "speechEngine",
            Some(Value::String(engine.as_str().to_owned())),
        )?;
        self.notify_wake(WakeChange::SpeechEngine);
        Ok(())
    }

    fn set_trimmed_optional(&self, key: &str, value: &str) -> Result<(), CoreError> {
        let trimmed = value.trim();
        if trimmed.is_empty() {
            self.set_value(key, None)
        } else {
            self.set_value(key, Some(Value::String(trimmed.to_owned())))
        }
    }

    fn store_rules(&self, key: &str, value: &str, fallback: &str) -> Result<(), CoreError> {
        let trimmed = value.trim();
        if trimmed.is_empty() || trimmed == fallback {
            self.set_value(key, None)
        } else {
            self.set_value(key, Some(Value::String(trimmed.to_owned())))
        }
    }
}
