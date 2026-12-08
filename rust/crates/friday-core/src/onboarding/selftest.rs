use crate::home::FridayHome;
use crate::memory::Memory;
use crate::settings::Settings;

use super::selftest_flows::{
    control_double_tap_selftest, hooks_and_interview_selftest, languages_and_gestures_selftest,
};
use super::{
    FlightRect, JumpStep, ModelPath, Onboarding, OnboardingStage, OnboardingState,
    PermissionStepKind, PreSignInStep, TutorialStep, flight_frame,
};

pub fn onboarding_selftest(home: &FridayHome, settings: &Settings) -> bool {
    let file = home.join("onboarding-selftest.json");
    let _removed = std::fs::remove_file(&file).ok();
    let memory = Memory::new(home.path());

    let mut onboarding = Onboarding::from_file(file.clone());
    if !onboarding.is_needed() {
        eprintln!("onboarding: fresh onboarding should be needed");
        return false;
    }
    if onboarding.mark_completed(settings, &memory).is_err() || onboarding.is_needed() {
        eprintln!("onboarding: mark_completed failed");
        return false;
    }
    let mut reloaded = Onboarding::from_file(file.clone());
    if reloaded.is_needed() {
        eprintln!("onboarding: reloaded onboarding should remain completed");
        return false;
    }
    if reloaded.replay().is_err() || !reloaded.is_needed() {
        eprintln!("onboarding: replay did not reset needed flag");
        return false;
    }
    if reloaded.mark_completed(settings, &memory).is_err() {
        eprintln!("onboarding: second mark_completed failed");
        return false;
    }
    let core = memory.core();
    let lang_lines: Vec<&str> = core
        .lines()
        .filter(|line| line.starts_with("- Language:"))
        .collect();
    let _removed = std::fs::remove_file(&file).ok();
    if lang_lines.len() != 1
        || lang_lines
            .first()
            .is_none_or(|line| !line.contains("Always reply in"))
    {
        eprintln!("onboarding: unexpected language memory lines: {lang_lines:?}");
        return false;
    }
    true
}

pub fn friday_onboarding_selftest(home: &FridayHome, settings: &Settings) -> bool {
    if !base_state_selftest() {
        eprintln!("friday-onboarding: base state selftest failed");
        return false;
    }
    if !hooks_and_interview_selftest(home) {
        return false;
    }
    if !languages_and_gestures_selftest(settings) {
        return false;
    }
    if !control_double_tap_selftest() {
        eprintln!("friday-onboarding: double-tap Control detection failed");
        return false;
    }
    true
}

fn base_state_selftest() -> bool {
    let mut state = OnboardingState::new();
    if state.stage != OnboardingStage::PreSignIn(PreSignInStep::WhatIsFriday) {
        return false;
    }
    for &expected in PreSignInStep::ALL.iter().skip(1) {
        state.advance_pre_sign_in();
        if state.stage != OnboardingStage::PreSignIn(expected) {
            return false;
        }
    }
    state.back_pre_sign_in();
    if state.stage != OnboardingStage::PreSignIn(PreSignInStep::Subagents) {
        return false;
    }
    state.advance_pre_sign_in();
    state.advance_pre_sign_in();
    if state.stage != OnboardingStage::NotchPermissions || !state.is_signed_in {
        return false;
    }
    for _ in 0..4 {
        state.advance_permission_flow(true);
    }
    if state.stage != OnboardingStage::TourInvite
        || !state
            .granted_permissions
            .contains(&PermissionStepKind::Microphone)
        || !state
            .granted_permissions
            .contains(&PermissionStepKind::ScreenRecording)
        || !state
            .granted_permissions
            .contains(&PermissionStepKind::Accessibility)
    {
        return false;
    }
    state.start_welcome_tour();
    if state.stage != OnboardingStage::Tutorial(TutorialStep::MicCheck) {
        return false;
    }

    state.note_mic_level(0.9);
    for _ in 0..40 {
        state.note_mic_level(0.08);
    }
    if state.mic_confirmed {
        return false;
    }
    for _ in 0..15 {
        state.note_mic_level(0.5);
    }
    if !state.mic_confirmed
        || OnboardingState::mic_names(&["CADefaultDeviceAggregate-1234-0", "Built-in Mic", ""])
            != vec!["Built-in Mic".to_owned()]
    {
        return false;
    }
    tutorial_and_matrix_selftest(&mut state)
}

fn tutorial_and_matrix_selftest(state: &mut OnboardingState) -> bool {
    state.jump(JumpStep::VoiceHello);
    state.note_voice_hello("hi", "");
    if state.voice_hello_state == "done" {
        return false;
    }
    state.note_voice_hello("hi", "Hello there");
    if state.voice_hello_state != "done" || state.voice_hello_reply != "Hello there" {
        return false;
    }

    state.jump(JumpStep::MicCheck);
    state.trigger_out_of_turn_shortcut_guard();
    if !state
        .out_of_turn_notice
        .as_deref()
        .is_some_and(|n| n.contains("finish the tour first"))
    {
        return false;
    }

    state.jump(JumpStep::FridayInterview);
    for answer in [
        "Building a Rust code assistant",
        "Writing docs and PR reviews",
        "Zed, Terminal, and Chrome",
        "Reviewing PRs automatically",
    ] {
        state.submit_interview_answer(answer);
    }
    let _pairs = state.finish_interview();
    if !state.interview_done
        || !state
            .completed_tutorial_steps
            .contains(&TutorialStep::FridayInterview)
    {
        return false;
    }

    state.jump(JumpStep::ReadyToStart);
    state.choose_model_path(ModelPath::OwnKey, true);
    if state.waiting_for_model != Some(ModelPath::OwnKey)
        || state.stage != OnboardingStage::PreSignIn(PreSignInStep::ReadyToStart)
    {
        return false;
    }
    state.complete_local_sign_in();
    if state.waiting_for_model.is_some() || state.stage != OnboardingStage::NotchPermissions {
        return false;
    }

    state.jump(JumpStep::TextMode);
    if !state.trigger_text_mode_double_tap()
        || !state
            .completed_tutorial_steps
            .contains(&TutorialStep::TextMode)
    {
        return false;
    }

    state.jump(JumpStep::SkipWinBack);
    if !state.show_skip_win_back {
        return false;
    }
    state.confirm_skip_tour();
    if state.stage != OnboardingStage::Completed || !state.skipped_tour || state.show_skip_win_back
    {
        return false;
    }

    for &step in JumpStep::SCREENSHOT_MATRIX {
        state.jump(step);
        if state.current_jump_step() != step {
            return false;
        }
    }
    if JumpStep::SCREENSHOT_MATRIX.len() != 28
        || PreSignInStep::ALL.len() != 11
        || TutorialStep::ALL.len() != 13
    {
        return false;
    }

    let island = FlightRect {
        x: 620.0,
        y: 860.0,
        width: 200.0,
        height: 34.0,
    };
    let end = flight_frame(720.0, 420.0, island, 1.0);
    if !island.contains_point(end.mid_x(), end.mid_y()) {
        return false;
    }

    state.replay_from_beginning();
    state.stage == OnboardingStage::PreSignIn(PreSignInStep::WhatIsFriday)
        && !state.is_signed_in
        && state.completed_tutorial_steps.is_empty()
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;
    use std::path::PathBuf;

    use crate::home::FridayHome;
    use crate::onboarding::check_no_forbidden_media_in_dir;
    use crate::settings::Settings;

    use super::{friday_onboarding_selftest, onboarding_selftest};

    #[test]
    fn onboarding_and_friday_onboarding_selftests_pass() -> Result<(), Box<dyn std::error::Error>> {
        let unique = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_nanos());
        let scratch =
            std::env::temp_dir().join(format!("friday-onb-test-{}-{unique}", std::process::id()));
        std::fs::create_dir_all(&scratch)?;
        let home = FridayHome::resolve_with(scratch.to_str(), None)?;
        let settings = Settings::load(&home, BTreeMap::new())?;

        assert!(onboarding_selftest(&home, &settings));
        assert!(friday_onboarding_selftest(&home, &settings));

        let ui_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../ui/src/onboarding");
        assert!(check_no_forbidden_media_in_dir(&ui_dir));

        let _removed = std::fs::remove_dir_all(&scratch).ok();
        Ok(())
    }
}
