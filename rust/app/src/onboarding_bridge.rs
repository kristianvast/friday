use std::sync::{Arc, Mutex, PoisonError};

use friday_core::account::Account;
use friday_core::agent::AgentPhase;
use friday_core::home::FridayHome;
use friday_core::log::Log;
use friday_core::memory::Memory;
use friday_core::onboarding::{
    JumpStep, ModelPath, Onboarding, OnboardingStage, OnboardingState, TutorialStep,
};
use friday_core::settings::Settings;
use friday_core::skills::SkillsStore;
use friday_core::talk::GestureEvent;
use friday_core::voice_preview::preview_data_url;
use serde::Deserialize;
use tauri::{AppHandle, Emitter, Manager, State};

use crate::onboarding_actions;
use crate::onboarding_window;

#[derive(Debug, Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub(crate) enum OnboardingAction {
    AdvancePreSignIn,
    BackPreSignIn,
    Jump {
        step: JumpStep,
    },
    SetDock {
        in_dock: bool,
    },
    PickDiscovery {
        channel: Option<String>,
        detail: String,
    },
    PickAppLanguage {
        code: String,
    },
    PickVoiceLanguage {
        code: String,
    },
    PickAppearance {
        avatar: Option<String>,
        color: Option<String>,
    },
    PickVoice {
        voice_id: String,
    },
    ToggleSkill {
        skill_id: String,
    },
    OptOutSubagents,
    ChooseModelPath {
        path: ModelPath,
    },
    AdvancePermission {
        simulate_grant: bool,
    },
    StartTour,
    AdvanceTutorial,
    BackTutorial,
    EnterTutorial {
        step: TutorialStep,
    },
    OpenSkipWinBack,
    DismissSkipWinBack,
    ConfirmSkipTour,
    SkipOnboarding,
    Replay,
    SubmitInterview {
        answer: String,
    },
    FinishInterview,
    SkipInterview,
    TriggerTextMode,
    NoteGesture {
        gesture_id: String,
    },
    NoteMicLevel {
        level: f32,
    },
    SetSpeakerVolume {
        percent: u8,
        confirmed: bool,
    },
    AwaitVoiceHello {
        typed: Option<String>,
    },
    CompleteFinale,
    DismissOutOfTurn,
    Close,
}

pub(crate) struct OnboardingBridge {
    pub(crate) persistence: Mutex<Onboarding>,
    pub(crate) state: Mutex<OnboardingState>,
    pub(crate) settings: Arc<Settings>,
    pub(crate) account: Arc<Account>,
    pub(crate) memory: Arc<Memory>,
    pub(crate) skills: Mutex<SkillsStore>,
}

pub(crate) fn init(
    app: &AppHandle,
    home: &FridayHome,
    settings: &Arc<Settings>,
    account: &Arc<Account>,
) {
    let persistence = Onboarding::open(home);
    let memory = Arc::new(Memory::new(home.path()));
    let skills = SkillsStore::open(home);
    let mut state = OnboardingState::new();
    state.picked_app_language_code = settings.app_language();
    state.picked_voice_language_code = settings.voice_language();
    state.picked_voice_id = settings.voice();
    state.added_to_dock = settings.show_in_dock();
    state.is_signed_in = account.signed_in();
    state.can_talk = account.signed_in();
    state.unavailable_skill_ids = SkillsStore::unavailable_ids()
        .into_iter()
        .map(str::to_owned)
        .collect();
    state.friday_chat_installed =
        friday_core::subagents::desk_locate::installed_location().is_some();
    state.omo_installed = crate::dashboard::commands_agents::find_on_path("omo").is_some();

    app.manage(OnboardingBridge {
        persistence: Mutex::new(persistence),
        state: Mutex::new(state),
        settings: Arc::clone(settings),
        account: Arc::clone(account),
        memory,
        skills: Mutex::new(skills),
    });

    let mut account_rx = account.subscribe_state();
    let watch_app = app.clone();
    tauri::async_runtime::spawn(async move {
        while account_rx.changed().await.is_ok() {
            let signed_in = account_rx.borrow_and_update().signed_in();
            on_account_changed(&watch_app, signed_in);
        }
    });
}

fn on_account_changed(app: &AppHandle, signed_in: bool) {
    let Some(bridge) = app.try_state::<OnboardingBridge>() else {
        return;
    };
    let mut state = bridge.state.lock().unwrap_or_else(PoisonError::into_inner);
    state.is_signed_in = signed_in;
    state.can_talk = signed_in;
    let should_emit = if signed_in && state.waiting_for_model.is_some() {
        state.complete_local_sign_in();
        true
    } else {
        false
    };
    let snapshot = state.clone();
    drop(state);
    if should_emit {
        onboarding_window::set_on_top(app, true);
        emit_state(app, &snapshot);
        onboarding_window::resize_for_stage(app, snapshot.stage, snapshot.show_step_jumper);
    }
}

pub(crate) fn is_needed(app: &AppHandle) -> bool {
    app.try_state::<OnboardingBridge>().is_some_and(|bridge| {
        bridge
            .persistence
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_needed()
    })
}

pub(crate) fn maybe_open_on_launch(app: &AppHandle, cli_args: &[String]) {
    let Some(bridge) = app.try_state::<OnboardingBridge>() else {
        return;
    };
    let forced = cli_args.iter().any(|a| a == "--friday-onboarding");
    let clean = forced && cli_args.iter().any(|a| a == "--friday-clean");
    let step_arg = cli_args
        .iter()
        .position(|a| a == "--friday-step")
        .and_then(|idx| cli_args.get(idx + 1))
        .and_then(|raw| JumpStep::parse(raw));

    let mut persistence = bridge
        .persistence
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    if forced && !persistence.is_needed() {
        let _reset = persistence.replay();
    }
    let needed = persistence.is_needed();
    drop(persistence);
    if !needed {
        return;
    }

    let mut state = bridge.state.lock().unwrap_or_else(PoisonError::into_inner);
    state.clean_capture_mode = clean;
    state.show_step_jumper = forced && !clean;
    if let Some(step) = step_arg {
        state.jump(step);
    }
    let initial_stage = state.stage;
    let show_jumper = state.show_step_jumper;
    drop(state);

    if let Err(err) = onboarding_window::open(app, initial_stage, step_arg, clean, show_jumper) {
        Log::write(&format!("onboarding: open failed: {err}"));
    }
}

pub(crate) fn replay(app: &AppHandle) {
    let Some(bridge) = app.try_state::<OnboardingBridge>() else {
        return;
    };
    let mut persistence = bridge
        .persistence
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    if let Err(err) = persistence.replay() {
        Log::write(&format!("onboarding: replay save failed: {err}"));
    }
    drop(persistence);

    let mut state = bridge.state.lock().unwrap_or_else(PoisonError::into_inner);
    state.replay_from_beginning();
    let snapshot = state.clone();
    drop(state);
    if let Err(err) = onboarding_window::open(
        app,
        snapshot.stage,
        Some(JumpStep::WhatIsFriday),
        false,
        false,
    ) {
        Log::write(&format!("onboarding: replay open failed: {err}"));
    }
    emit_state(app, &snapshot);
}

fn change(app: &AppHandle, mutate: impl FnOnce(&mut OnboardingState) -> bool) {
    let Some(bridge) = app.try_state::<OnboardingBridge>() else {
        return;
    };
    let mut state = bridge.state.lock().unwrap_or_else(PoisonError::into_inner);
    if !mutate(&mut state) {
        return;
    }
    let snapshot = state.clone();
    drop(state);
    emit_state(app, &snapshot);
}

pub(crate) fn on_mic_level(app: &AppHandle, level: f32) {
    change(app, |state| {
        let checking = state.stage == OnboardingStage::Tutorial(TutorialStep::MicCheck);
        if checking {
            state.note_mic_level(level);
        }
        checking
    });
}

pub(crate) fn on_voice_phase(app: &AppHandle, phase: AgentPhase) {
    let shown = match phase {
        AgentPhase::Connecting | AgentPhase::Listening => "listening",
        AgentPhase::Thinking | AgentPhase::Acting => "thinking",
        AgentPhase::Speaking => "speaking",
        AgentPhase::Idle | AgentPhase::Error => "waiting",
    };
    change(app, |state| {
        let greeting = state.stage == OnboardingStage::Tutorial(TutorialStep::VoiceHello)
            && state.voice_hello_state != "done"
            && state.voice_hello_state != shown;
        if greeting {
            shown.clone_into(&mut state.voice_hello_state);
        }
        greeting
    });
}

pub(crate) fn on_voice_exchange(app: &AppHandle, heard: &str, reply: &str) {
    change(app, |state| {
        let greeting = state.stage == OnboardingStage::Tutorial(TutorialStep::VoiceHello);
        if greeting {
            state.note_voice_hello(heard, reply);
        }
        greeting
    });
}

pub(crate) fn on_gesture(app: &AppHandle, event: GestureEvent) {
    let gesture = match event {
        GestureEvent::Edit => "twice",
        GestureEvent::SendEdit => "tap",
        GestureEvent::DictationSubmitted => "dictate",
        GestureEvent::Toggle
        | GestureEvent::HoldStarted
        | GestureEvent::HoldReleased
        | GestureEvent::HoldCancelled
        | GestureEvent::DictationStarted
        | GestureEvent::DictationDiscarded => return,
    };
    change(app, |state| {
        let OnboardingStage::Tutorial(step) = state.stage else {
            return false;
        };
        if step == TutorialStep::TextMode && event == GestureEvent::Edit {
            state.trigger_text_mode_double_tap()
        } else {
            step.expected_gesture() == Some(gesture) && state.note_gesture(gesture)
        }
    });
}

pub(crate) fn emit_state(app: &AppHandle, state: &OnboardingState) {
    if let Err(err) = app.emit("onboarding-state", state) {
        Log::write(&format!("onboarding: emit state failed: {err}"));
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri injects State by value"
)]
pub(crate) fn onboarding_state(bridge: State<'_, OnboardingBridge>) -> OnboardingState {
    bridge
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone()
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri injects AppHandle by value"
)]
pub(crate) fn onboarding_speaker_test(app: AppHandle) {
    crate::voice_bridge::play_test_sound(&app);
}

#[tauri::command]
pub(crate) fn onboarding_voice_preview(voice_id: &str) -> Result<String, String> {
    preview_data_url(voice_id).ok_or_else(|| format!("unknown voice '{voice_id}'"))
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri injects AppHandle and State by value"
)]
pub(crate) fn onboarding_action(
    app: AppHandle,
    bridge: State<'_, OnboardingBridge>,
    action: OnboardingAction,
) -> OnboardingState {
    onboarding_actions::apply(&app, &bridge, action)
}

#[cfg(test)]
mod tests {
    use super::OnboardingAction;

    #[test]
    fn accepts_the_fields_the_ui_sends() {
        for action in [
            r#"{"type":"setDock","inDock":true}"#,
            r#"{"type":"pickVoice","voiceId":"Kore"}"#,
            r#"{"type":"toggleSkill","skillId":"spotify"}"#,
            r#"{"type":"advancePermission","simulateGrant":false}"#,
            r#"{"type":"noteGesture","gestureId":"tap"}"#,
        ] {
            assert!(
                serde_json::from_str::<OnboardingAction>(action).is_ok(),
                "{action}"
            );
        }
    }
}
