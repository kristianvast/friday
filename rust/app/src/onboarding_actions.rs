use std::sync::{Arc, PoisonError};

use friday_core::account::Account;
use friday_core::cloud_coding::CloudCodingController;
use friday_core::log::Log;
use friday_core::onboarding::{
    InterviewPair, ModelPath, OnboardingStage, OnboardingState, PreSignInAdvance, PreSignInStep,
    TutorialStep, save_interview_to_memory,
};
use friday_core::plugins::{FRIDAY_CHAT_ID, PluginError};
use tauri::{AppHandle, Manager};

use crate::dashboard::DashboardState;
use crate::dashboard::commands_agents::find_on_path;
use crate::onboarding_bridge::{OnboardingAction, OnboardingBridge, emit_state};
use crate::{onboarding_window, signin, voice_bridge};

#[derive(Default)]
enum AsyncEffect {
    #[default]
    None,
    StartSignIn,
    InstallSubagents,
}

#[derive(Default)]
struct ApplyEffects {
    mark_done: bool,
    close: bool,
    async_effect: AsyncEffect,
}

pub(crate) fn apply(
    app: &AppHandle,
    bridge: &OnboardingBridge,
    action: OnboardingAction,
) -> OnboardingState {
    let mut state = bridge.state.lock().unwrap_or_else(PoisonError::into_inner);
    let prev_stage = state.stage;
    let effects = dispatch_action(bridge, &mut state, action);
    let snapshot = state.clone();
    drop(state);

    if effects.mark_done {
        let mut p = bridge
            .persistence
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        let _saved = p.mark_completed(&bridge.settings, &bridge.memory);
    }
    match effects.async_effect {
        AsyncEffect::None => {}
        AsyncEffect::StartSignIn => signin::start_sign_in(app),
        AsyncEffect::InstallSubagents => spawn_background_subagents_install(app.clone()),
    }
    if snapshot.stage != prev_stage && !effects.close {
        onboarding_window::resize_for_stage(app, snapshot.stage, snapshot.show_step_jumper);
    }
    onboarding_window::set_on_top(app, snapshot.waiting_for_model.is_none());
    voice_bridge::meter_microphone(
        app,
        !effects.close && snapshot.stage == OnboardingStage::Tutorial(TutorialStep::MicCheck),
    );
    emit_state(app, &snapshot);
    if effects.close {
        onboarding_window::close(app);
    }
    snapshot
}

fn dispatch_action(
    bridge: &OnboardingBridge,
    state: &mut OnboardingState,
    action: OnboardingAction,
) -> ApplyEffects {
    use OnboardingAction as A;
    let mut effects = ApplyEffects::default();
    match action {
        A::AdvancePreSignIn => {
            if apply_advance_pre_sign_in(bridge, state) {
                effects.async_effect = AsyncEffect::InstallSubagents;
            }
        }
        A::BackPreSignIn => state.back_pre_sign_in(),
        A::Jump { step } => state.jump(step),
        A::SetDock { in_dock } => {
            state.added_to_dock = in_dock;
            let _saved = bridge.settings.set_show_in_dock(in_dock);
            crate::platform::show_on_desktop(in_dock);
            state.advance_pre_sign_in();
        }
        A::PickDiscovery { channel, detail } => {
            state.picked_discovery_channel = channel;
            state.other_discovery_detail = detail;
        }
        A::PickAppLanguage { code } => {
            let _saved = bridge.settings.set_app_language(&code);
            state.picked_app_language_code = code;
        }
        A::PickVoiceLanguage { code } => {
            let _saved = bridge.settings.set_voice_language(&code);
            state.picked_voice_language_code = code;
        }
        A::PickAppearance { avatar, color } => {
            if let Some(a) = avatar {
                state.picked_eye_avatar = a;
            }
            if let Some(c) = color {
                state.picked_eye_color = c;
            }
        }
        A::PickVoice { voice_id } => {
            let _saved = bridge.settings.set_voice(&voice_id);
            state.picked_voice_id = voice_id;
        }
        A::ToggleSkill { skill_id } => toggle_skill(state, skill_id),
        A::OptOutSubagents => {
            let _outcome = state.opt_out_subagents();
        }
        A::ChooseModelPath { path } => {
            if apply_model_path(bridge, state, path) {
                effects.async_effect = AsyncEffect::StartSignIn;
            }
        }
        A::AdvancePermission { simulate_grant } => state.advance_permission_flow(simulate_grant),
        A::StartTour => state.start_welcome_tour(),
        A::AdvanceTutorial => {
            state.advance_tutorial();
            effects.mark_done = state.stage == OnboardingStage::Completed;
        }
        A::BackTutorial => state.back_tutorial(),
        A::EnterTutorial { step } => state.enter_tutorial(step),
        A::OpenSkipWinBack => state.show_skip_win_back = true,
        A::DismissSkipWinBack => state.show_skip_win_back = false,
        A::ConfirmSkipTour => {
            state.confirm_skip_tour();
            effects.mark_done = true;
        }
        A::SkipOnboarding => {
            state.stage = OnboardingStage::Completed;
            effects.mark_done = true;
            effects.close = true;
        }
        A::Replay => apply_replay(bridge, state),
        A::SubmitInterview { answer } => {
            let _next = state.submit_interview_answer(&answer);
        }
        A::FinishInterview => save_interview(bridge, state.finish_interview().as_deref()),
        A::SkipInterview => save_interview(bridge, state.skip_interview().as_deref()),
        A::TriggerTextMode => {
            let _matched = state.trigger_text_mode_double_tap();
        }
        A::NoteGesture { gesture_id } => {
            let _matched = state.note_gesture(&gesture_id);
        }
        A::NoteMicLevel { level } => state.note_mic_level(level),
        A::SetSpeakerVolume { percent, confirmed } => {
            apply_speaker_volume(state, percent, confirmed);
        }
        A::AwaitVoiceHello { typed } => apply_voice_hello(state, typed),
        A::CompleteFinale => {
            state.finale_drawing_shown = true;
            state.completed_tutorial_steps.insert(TutorialStep::Finale);
        }
        A::DismissOutOfTurn => state.out_of_turn_notice = None,
        A::Close => effects.close = true,
    }
    effects
}

fn apply_advance_pre_sign_in(bridge: &OnboardingBridge, state: &mut OnboardingState) -> bool {
    if state.stage == OnboardingStage::PreSignIn(PreSignInStep::Subagents) {
        state.friday_chat_opted_out = false;
    }
    match state.advance_pre_sign_in() {
        PreSignInAdvance::SkillsChosen(chosen) => {
            let refs: Vec<&str> = chosen.iter().map(String::as_str).collect();
            let _saved = bridge
                .skills
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .set_enabled(&refs);
            false
        }
        PreSignInAdvance::InstallSubagents => {
            state.subagents_installing = true;
            "Installing in the background…".clone_into(&mut state.subagents_status);
            true
        }
        PreSignInAdvance::None | PreSignInAdvance::DiscoveryPicked { .. } => false,
    }
}

fn spawn_background_subagents_install(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        let mut status_note = String::new();
        if friday_core::subagents::desk_locate::installed_location().is_none()
            && let Some(dash) = app.try_state::<Arc<DashboardState>>()
        {
            if dash
                .plugins
                .store()
                .iter()
                .all(|item| item.id != FRIDAY_CHAT_ID)
            {
                let _refreshed = dash.plugins.refresh_store().await;
            }
            if let Some(listing) = dash
                .plugins
                .store()
                .into_iter()
                .find(|item| item.id == FRIDAY_CHAT_ID)
            {
                match dash.plugins.install(&listing).await {
                    Ok(()) => Log::write("onboarding: background Friday Chat install finished"),
                    Err(PluginError::UnsupportedPlatform { target, .. }) => {
                        Log::write(&format!(
                            "onboarding: Friday Chat app not yet published for {target}"
                        ));
                    }
                    Err(err) => {
                        Log::write(&format!(
                            "onboarding: background Friday Chat install failed: {err}"
                        ));
                        "Could not finish installing Friday Chat. You can install from Extensions later."
                            .clone_into(&mut status_note);
                    }
                }
            }
        }
        let chat_installed = friday_core::subagents::desk_locate::installed_location().is_some();
        let omo_installed = find_on_path("omo").is_some();
        sync_cloud_coding(&app).await;
        if let Some(bridge) = app.try_state::<OnboardingBridge>() {
            let snapshot = {
                let mut state = bridge.state.lock().unwrap_or_else(PoisonError::into_inner);
                state.friday_chat_installed = chat_installed;
                state.omo_installed = omo_installed;
                state.subagents_installing = false;
                state.subagents_status = status_note;
                state.clone()
            };
            emit_state(&app, &snapshot);
        }
    });
}

/// Registers Friday Cloud with omo again, so models show up right after Friday Chat installs.
pub(crate) async fn sync_cloud_coding(app: &AppHandle) {
    let coding = app
        .try_state::<Arc<CloudCodingController>>()
        .map(|coding| Arc::clone(&coding));
    let signed_in = app
        .try_state::<Arc<Account>>()
        .is_some_and(|account| account.is_signed_in());
    if let Some(coding) = coding {
        coding.sync_for_signed_in(signed_in).await;
    }
}

fn toggle_skill(state: &mut OnboardingState, skill_id: String) {
    if !state.unavailable_skill_ids.contains(&skill_id)
        && !state.selected_skill_ids.remove(&skill_id)
    {
        state.selected_skill_ids.insert(skill_id);
    }
}

fn apply_model_path(
    bridge: &OnboardingBridge,
    state: &mut OnboardingState,
    path: ModelPath,
) -> bool {
    if path == ModelPath::SignIn && bridge.account.signed_in() {
        state.complete_local_sign_in();
        return false;
    }
    state.choose_model_path(path, true);
    path == ModelPath::SignIn
}

fn apply_replay(bridge: &OnboardingBridge, state: &mut OnboardingState) {
    let _reset = bridge
        .persistence
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .replay();
    state.replay_from_beginning();
}

fn save_interview(bridge: &OnboardingBridge, pairs: Option<&[InterviewPair]>) {
    if let Some(pairs) = pairs {
        save_interview_to_memory(pairs, &bridge.memory);
    }
}

fn apply_speaker_volume(state: &mut OnboardingState, percent: u8, confirmed: bool) {
    state.speaker_volume_percent = percent.min(100);
    if confirmed && state.speaker_volume_percent > 0 {
        state.speaker_confirmed = true;
        state
            .completed_tutorial_steps
            .insert(TutorialStep::SpeakerCheck);
    }
}

fn apply_voice_hello(state: &mut OnboardingState, typed: Option<String>) {
    state.await_voice_hello();
    if let Some(text) = typed
        && state.can_talk
    {
        let reply = format!("Nice to meet you, {}!", state.signed_in_first_name);
        state.note_voice_hello(&text, &reply);
    }
}
