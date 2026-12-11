use std::sync::Arc;

use friday_core::account::Account;
use friday_core::agent::{
    AgentConfig, AgentDeps, AgentHandle, AgentNotice, AgentPhase, AgentState, AudioDevice,
    LiveSessionFactory, SystemAudio, f32_to_pcm_le16,
};
use friday_core::input_tools::InputTools;
use friday_core::memory::{VertexMemoryModel, current_platform};
use friday_core::screen::{LassoState, ScreenService, ScreenTools};
use friday_core::settings::Settings;
use friday_core::talk::GestureEvent;
use tauri::{AppHandle, Manager};
use tokio::sync::broadcast::error::RecvError;

use crate::app_state::AppStateStore;
use crate::dashboard::DashboardState;
use crate::dashboard::commands_agents::find_on_path;
use crate::platform::Host;
use crate::{bridge, onboarding_bridge};

#[derive(Debug)]
pub(crate) struct VoiceBridge {
    agent: AgentHandle,
    audio: Arc<SystemAudio>,
}

pub(crate) fn init(
    app: &AppHandle,
    settings: &Arc<Settings>,
    account: &Arc<Account>,
) -> std::io::Result<()> {
    let Some(dash) = app.try_state::<Arc<DashboardState>>() else {
        return Err(std::io::Error::other("voice needs the dashboard state"));
    };
    let audio = Arc::new(SystemAudio::start()?);
    let factory = Arc::new(LiveSessionFactory::new(
        Arc::clone(account),
        Some(Arc::clone(&dash.provider)),
    ));
    let mut deps = AgentDeps::headless(Arc::clone(settings), Arc::clone(&dash.memory), factory);
    deps.audio = Arc::<SystemAudio>::clone(&audio);
    deps.plugins = Some(Arc::clone(&dash.plugins));
    deps.provider = Some(Arc::clone(&dash.provider));
    deps.services = Some(Arc::clone(&dash.connected));
    deps.memory_model = Some(Arc::new(VertexMemoryModel::from_provider(Arc::clone(
        &dash.provider,
    ))));
    if let Ok(host) = Host::connect() {
        let screen = Arc::new(ScreenService::new(
            host.screen_arc(),
            Arc::new(LassoState::default()),
        ));
        deps.desktop = Some(Arc::new(ScreenTools::new(
            Arc::clone(&screen),
            host.desktop_arc(),
            None,
        )));
        deps.screen = screen;
        let halo_app = app.clone();
        deps.input = Some(Arc::new(
            InputTools::new(
                host.input_arc(),
                Some(host.desktop_arc()),
                Some(host.field_arc()),
            )
            .with_pointer_halo(host.screen_arc(), move |sample| {
                crate::cursor_halo::sample(&halo_app, sample);
            }),
        ));
    }

    let mut config = AgentConfig::interactive(current_platform());
    config.speech_engine = settings.speech_engine();
    config.agents_addon = friday_core::subagents::desk_locate::installed_location().is_some();
    config.omo_installed = find_on_path("omo").is_some();
    let agent = tauri::async_runtime::block_on(async { AgentHandle::spawn(config, deps) });
    audio.attach(agent.clone());

    let mut states = agent.subscribe_state();
    let state_app = app.clone();
    tauri::async_runtime::spawn(async move {
        let mut shown = AgentState::default();
        while states.changed().await.is_ok() {
            let state = states.borrow_and_update().clone();
            show_state(&state_app, &shown, &state);
            shown = state;
        }
    });

    let mut notices = agent.subscribe_notices();
    let notice_app = app.clone();
    tauri::async_runtime::spawn(async move {
        loop {
            match notices.recv().await {
                Ok(AgentNotice::Exchange { user, assistant }) => {
                    onboarding_bridge::on_voice_exchange(&notice_app, &user, &assistant);
                }
                Ok(_) | Err(RecvError::Lagged(_)) => {}
                Err(RecvError::Closed) => break,
            }
        }
    });

    let mut levels = audio.mic_level();
    let level_app = app.clone();
    tauri::async_runtime::spawn(async move {
        while levels.changed().await.is_ok() {
            let level = *levels.borrow_and_update();
            onboarding_bridge::on_mic_level(&level_app, level);
        }
    });

    app.manage(VoiceBridge { agent, audio });
    Ok(())
}

fn show_state(app: &AppHandle, shown: &AgentState, state: &AgentState) {
    if let Some(store) = app.try_state::<AppStateStore>() {
        let next = store.update(|island| {
            island.phase = state.phase.into();
            island.mic_level = f64::from(state.mic_level);
            island.out_level = f64::from(state.out_level);
            island.caption.clone_from(&state.caption);
            island.action_text.clone_from(&state.action_text);
            island.error_text.clone_from(&state.error_text);
            island.mic_closed = state.mic_closed;
            if shown.nudge != state.nudge {
                island.nudge.clone_from(&state.nudge);
            }
        });
        bridge::emit_state(app, &next);
    }
    if shown.phase != state.phase {
        onboarding_bridge::on_voice_phase(app, state.phase);
    }
}

pub(crate) fn is_active(app: &AppHandle) -> bool {
    app.try_state::<VoiceBridge>()
        .is_some_and(|voice| voice.agent.subscribe_state().borrow().phase != AgentPhase::Idle)
}

pub(crate) fn gesture(app: &AppHandle, event: GestureEvent) {
    if let Some(voice) = app.try_state::<VoiceBridge>() {
        voice.agent.handle_gesture(event);
    }
}

pub(crate) fn play_test_sound(app: &AppHandle) {
    const RATE: u16 = 24_000;
    let Some(voice) = app.try_state::<VoiceBridge>() else {
        return;
    };
    let mut chime = Vec::new();
    for pitch in [660.0_f32, 880.0, 1320.0] {
        for n in 0..RATE / 4 {
            let at = f32::from(n) / f32::from(RATE);
            let fade = (at * 40.0).min(1.0) * ((0.25 - at) * 12.0).min(1.0);
            chime.push((at * pitch * std::f32::consts::TAU).sin() * 0.3 * fade);
        }
    }
    voice.audio.play(&f32_to_pcm_le16(&chime));
}

pub(crate) fn meter_microphone(app: &AppHandle, on: bool) {
    if let Some(voice) = app.try_state::<VoiceBridge>() {
        voice.audio.meter(on);
    }
}

impl From<AgentPhase> for crate::app_state::AgentPhase {
    fn from(phase: AgentPhase) -> Self {
        match phase {
            AgentPhase::Idle => Self::Idle,
            AgentPhase::Connecting => Self::Connecting,
            AgentPhase::Listening => Self::Listening,
            AgentPhase::Thinking => Self::Thinking,
            AgentPhase::Speaking => Self::Speaking,
            AgentPhase::Acting => Self::Acting,
            AgentPhase::Error => Self::Error,
        }
    }
}
