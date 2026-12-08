use std::collections::BTreeSet;

use serde::{Deserialize, Serialize};

use super::types::{
    FlightRect, InterviewLine, ModelPath, NotchCardPhase, OnboardingStage, PermissionStepKind,
    PreSignInStep, TutorialStep,
};

pub const EDIT_TEXT_SAMPLE: &str = "hey can u send me the goat pics";

#[expect(
    clippy::struct_excessive_bools,
    reason = "mirrors FridayOnboardingState UI flags across all 28 onboarding steps"
)]
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OnboardingState {
    pub stage: OnboardingStage,
    pub added_to_dock: bool,
    pub picked_discovery_channel: Option<String>,
    pub other_discovery_detail: String,
    pub picked_app_language_code: String,
    pub picked_voice_language_code: String,
    pub picked_eye_avatar: String,
    pub picked_eye_color: String,
    pub hatch_completed: bool,
    pub picked_voice_id: String,
    pub selected_skill_ids: BTreeSet<String>,
    pub unavailable_skill_ids: BTreeSet<String>,
    pub friday_chat_installed: bool,
    pub friday_chat_opted_out: bool,
    pub omo_installed: bool,
    pub subagents_installing: bool,
    pub subagents_status: String,
    pub is_signed_in: bool,
    pub signed_in_first_name: String,
    pub sign_in_error: Option<String>,
    pub waiting_for_model: Option<ModelPath>,
    pub notch_card_phase: NotchCardPhase,
    pub active_permission_step: PermissionStepKind,
    pub granted_permissions: BTreeSet<PermissionStepKind>,
    pub show_permission_guide: bool,
    pub guide_drag_completed: bool,
    pub tour_music_muted: bool,
    pub completed_tutorial_steps: BTreeSet<TutorialStep>,
    pub furthest_tutorial_step_index: usize,
    pub show_skip_win_back: bool,
    pub skipped_tour: bool,
    pub out_of_turn_notice: Option<String>,
    pub mic_level: f32,
    pub mic_levels_history: Vec<f32>,
    pub mic_confirmed: bool,
    #[serde(skip)]
    pub(crate) mic_speech_run: u32,
    pub selected_mic_name: String,
    pub available_mic_names: Vec<String>,
    pub speaker_volume_percent: u8,
    pub speaker_confirmed: bool,
    pub voice_hello_state: String,
    pub voice_hello_use_typing: bool,
    pub voice_hello_reply: String,
    pub interview_transcript: Vec<InterviewLine>,
    pub interview_use_typing: bool,
    pub interview_done: bool,
    #[serde(skip)]
    pub(crate) interview_saved: bool,
    #[serde(skip)]
    live_user_line_id: Option<String>,
    #[serde(skip)]
    live_friday_line_id: Option<String>,
    #[serde(skip)]
    next_line_seq: u64,
    pub email_draft_text: String,
    pub dictation_text: String,
    pub edit_text: String,
    pub finale_drawing_shown: bool,
    pub clean_capture_mode: bool,
    pub show_step_jumper: bool,
    pub can_talk: bool,
    pub can_drive: bool,
}

impl Default for OnboardingState {
    fn default() -> Self {
        Self::new()
    }
}

impl OnboardingState {
    pub fn new() -> Self {
        Self {
            stage: OnboardingStage::PreSignIn(PreSignInStep::WhatIsFriday),
            added_to_dock: false,
            picked_discovery_channel: None,
            other_discovery_detail: String::new(),
            picked_app_language_code: "en".to_owned(),
            picked_voice_language_code: "auto".to_owned(),
            picked_eye_avatar: "classic".to_owned(),
            picked_eye_color: "mint".to_owned(),
            hatch_completed: false,
            picked_voice_id: "Aoede".to_owned(),
            selected_skill_ids: default_preselected_skills(),
            unavailable_skill_ids: BTreeSet::new(),
            friday_chat_installed: false,
            friday_chat_opted_out: false,
            omo_installed: false,
            subagents_installing: false,
            subagents_status: String::new(),
            is_signed_in: false,
            signed_in_first_name: "friend".to_owned(),
            sign_in_error: None,
            waiting_for_model: None,
            notch_card_phase: NotchCardPhase::PermissionIntro,
            active_permission_step: PermissionStepKind::Microphone,
            granted_permissions: BTreeSet::new(),
            show_permission_guide: false,
            guide_drag_completed: false,
            tour_music_muted: false,
            completed_tutorial_steps: BTreeSet::new(),
            furthest_tutorial_step_index: 0,
            show_skip_win_back: false,
            skipped_tour: false,
            out_of_turn_notice: None,
            mic_level: 0.0,
            mic_levels_history: vec![0.08; 18],
            mic_confirmed: false,
            mic_speech_run: 0,
            selected_mic_name: "System Default".to_owned(),
            available_mic_names: vec!["System Default".to_owned()],
            speaker_volume_percent: 0,
            speaker_confirmed: false,
            voice_hello_state: "waiting".to_owned(),
            voice_hello_use_typing: false,
            voice_hello_reply: String::new(),
            interview_transcript: Vec::new(),
            interview_use_typing: true,
            interview_done: false,
            interview_saved: false,
            live_user_line_id: None,
            live_friday_line_id: None,
            next_line_seq: 1,
            email_draft_text: String::new(),
            dictation_text: String::new(),
            edit_text: EDIT_TEXT_SAMPLE.to_owned(),
            finale_drawing_shown: false,
            clean_capture_mode: false,
            show_step_jumper: false,
            can_talk: false,
            can_drive: false,
        }
    }

    pub fn tutorial_steps(&self) -> Vec<TutorialStep> {
        TutorialStep::ALL
            .iter()
            .copied()
            .filter(|s| *s != TutorialStep::FridayDrive || self.can_drive)
            .collect()
    }

    pub fn mic_names(devices: &[&str]) -> Vec<String> {
        devices
            .iter()
            .filter(|name| !name.is_empty() && !name.starts_with("CADefaultDeviceAggregate"))
            .map(|s| (*s).to_owned())
            .collect()
    }

    pub(crate) fn alloc_line_id(&mut self) -> String {
        let id = format!("line-{}", self.next_line_seq);
        self.next_line_seq = self.next_line_seq.saturating_add(1);
        id
    }

    pub(crate) fn interview_saved(&self) -> bool {
        self.interview_saved
    }

    pub(crate) fn mark_interview_saved(&mut self) {
        self.interview_saved = true;
    }

    pub(crate) fn live_line_id_mut(&mut self, from_friday: bool) -> &mut Option<String> {
        if from_friday {
            &mut self.live_friday_line_id
        } else {
            &mut self.live_user_line_id
        }
    }

    pub(crate) fn clear_live_lines(&mut self) {
        self.live_user_line_id = None;
        self.live_friday_line_id = None;
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PreSignInAdvance {
    None,
    DiscoveryPicked {
        channel: String,
        detail: Option<String>,
    },
    SkillsChosen(Vec<String>),
    InstallSubagents,
}

pub fn default_preselected_skills() -> BTreeSet<String> {
    [
        "google-workspace",
        "apple-notes",
        "apple-reminders",
        "notion",
        "ocr-and-documents",
        "claude-code",
        "linear",
        "github-pr-workflow",
        "excalidraw",
        "imessage",
        "spotify",
    ]
    .into_iter()
    .map(str::to_owned)
    .collect()
}

pub fn flight_frame(start_x: f64, start_y: f64, island: FlightRect, progress: f64) -> FlightRect {
    let clamped = progress.clamp(0.0, 1.0);
    let end_x = island.mid_x();
    let end_y = island.mid_y();
    let u = 1.0 - clamped;
    let bend_x = start_x + 128.0;
    let bend_y = start_y + (end_y - start_y) * 0.66;
    let cx = u * u * start_x + 2.0 * u * clamped * bend_x + clamped * clamped * end_x;
    let cy = u * u * start_y + 2.0 * u * clamped * bend_y + clamped * clamped * end_y;
    let arc = (clamped * std::f64::consts::PI).sin();
    let w = 68.0 * u + (island.width * 0.25).clamp(20.0, 30.0) * clamped + 18.0 * arc;
    let h = 52.0 * u + (island.height * 0.65).clamp(16.0, 22.0) * clamped + 12.0 * arc;
    FlightRect {
        x: cx - w / 2.0,
        y: cy - h / 2.0,
        width: w,
        height: h,
    }
}
