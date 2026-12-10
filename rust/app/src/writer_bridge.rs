use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use friday_core::account::Account;
use friday_core::home::FridayHome;
use friday_core::log::Log;
use friday_core::memory::Memory;
use friday_core::model::Vertex;
use friday_core::provider::Provider;
use friday_core::settings::Settings;
use friday_core::talk::{self, GestureEvent};
use friday_core::writer::{
    DictationTranscriber, FieldFacePhase, LazySpeechDictationTranscriber, MemoryTextField,
    NullWindowContext, VertexWriterModel, VoiceFaceInput, WriterDeps, WriterService,
    WriterUiSnapshot,
};
use friday_platform::TextField;
use tauri::{AppHandle, Manager, State};
use tokio::sync::mpsc;

use crate::app_state::{AgentPhase, AppStateStore};
use crate::platform::Host;
use crate::writer_overlay;

const FIELD_FACE_POLL: Duration = Duration::from_millis(150);

pub(crate) struct WriterBridge {
    pub(crate) service: Arc<WriterService>,
    draft: Mutex<String>,
}

impl std::fmt::Debug for WriterBridge {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WriterBridge").finish_non_exhaustive()
    }
}

impl WriterBridge {
    pub(crate) fn current_draft(&self) -> String {
        self.draft
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }

    pub(crate) fn set_draft(&self, value: String) {
        *self.draft.lock().unwrap_or_else(PoisonError::into_inner) = value;
    }
}

pub(crate) fn init_service(
    app: &AppHandle,
    home: &FridayHome,
    settings: &Arc<Settings>,
    account: &Arc<Account>,
) -> std::io::Result<(Arc<WriterService>, Option<Host>)> {
    let provider = Arc::new(
        Provider::from_home(home, Some(Arc::clone(account))).map_err(std::io::Error::other)?,
    );
    let vertex = Vertex::new(provider);
    let memory = Arc::new(Memory::new(home.path()));
    let model = Arc::new(VertexWriterModel::new(
        vertex,
        home.clone(),
        Arc::clone(&memory),
    ));

    let host = Host::connect().ok();
    let field: Arc<dyn TextField> = host.as_ref().map_or_else(
        || Arc::new(MemoryTextField::default()) as Arc<dyn TextField>,
        Host::field_arc,
    );
    let dictation: Arc<dyn DictationTranscriber> = Arc::new(LazySpeechDictationTranscriber::new(
        friday_core::writer::dictation::default_model_cache(&[]),
    ));

    let service = Arc::new(WriterService::new(WriterDeps {
        field,
        model,
        memory,
        settings: Arc::clone(settings),
        window_context: Arc::new(NullWindowContext),
        dictation,
    }));

    app.manage(WriterBridge {
        service: Arc::clone(&service),
        draft: Mutex::new(String::new()),
    });
    Ok((service, host))
}

pub(crate) fn init(
    app: &AppHandle,
    home: &FridayHome,
    settings: &Arc<Settings>,
    account: &Arc<Account>,
) -> std::io::Result<()> {
    let (service, host) = init_service(app, home, settings, account)?;

    let mut ui_rx = service.subscribe_ui();
    let ui_app = app.clone();
    tauri::async_runtime::spawn(async move {
        while ui_rx.changed().await.is_ok() {
            let snap = ui_rx.borrow_and_update().clone();
            writer_overlay::sync(&ui_app, &snap);
        }
    });

    if let Some(host_ref) = &host {
        let talk_key = host_ref.talk_key_arc();
        let gesture_service = Arc::clone(&service);
        let gesture_app = app.clone();
        tauri::async_runtime::spawn(async move {
            let (tx, mut rx) = mpsc::channel(16);
            let route_service = Arc::clone(&gesture_service);
            let route_app = gesture_app.clone();
            let driver = tokio::spawn(async move {
                let res = talk::drive(
                    &*talk_key,
                    || {
                        let active = route_app
                            .try_state::<AppStateStore>()
                            .is_some_and(|s| s.snapshot().phase != AgentPhase::Idle);
                        let route = route_service.route_for_press(active);
                        Log::write(&format!("talk: press routed to {route:?}"));
                        route
                    },
                    tx,
                )
                .await;
                if let Err(err) = res {
                    Log::write(&format!("writer: talk key listener stopped: {err}"));
                }
            });
            while let Some(event) = rx.recv().await {
                handle_talk_gesture(&gesture_app, &gesture_service, event).await;
            }
            driver.abort();
        });

        let poll_service = Arc::clone(&service);
        let poll_app = app.clone();
        tauri::async_runtime::spawn(async move {
            let mut ticker = tokio::time::interval(FIELD_FACE_POLL);
            loop {
                ticker.tick().await;
                let voice = poll_app
                    .try_state::<AppStateStore>()
                    .map(|store| voice_input_from_app(&store.snapshot()))
                    .unwrap_or_default();
                let _snap = poll_service.refresh_field_face(voice);
            }
        });
    }

    Ok(())
}

async fn handle_talk_gesture(app: &AppHandle, service: &Arc<WriterService>, event: GestureEvent) {
    Log::write(&format!("talk: right Ctrl gesture {event:?}"));
    crate::onboarding_bridge::on_gesture(app, event);
    match event {
        GestureEvent::Edit => {
            if let Err(err) = service.open_edit() {
                Log::write(&format!("writer: open_edit ignored: {err}"));
            }
        }
        GestureEvent::SendEdit => {
            let draft = app
                .try_state::<WriterBridge>()
                .map(|b| b.current_draft())
                .unwrap_or_default();
            if let Some(bridge) = app.try_state::<WriterBridge>() {
                bridge.set_draft(String::new());
            }
            writer_overlay::hand_back_focus(app).await;
            if let Err(err) = service.send_edit(&draft).await {
                Log::write(&format!("writer: send_edit stopped: {err}"));
            }
        }
        GestureEvent::DictationStarted => service.dictate_started(),
        GestureEvent::DictationDiscarded => service.dictate_discarded(),
        GestureEvent::Toggle
        | GestureEvent::HoldStarted
        | GestureEvent::HoldReleased
        | GestureEvent::HoldCancelled => crate::voice_bridge::gesture(app, event),
        GestureEvent::DictationSubmitted => {}
    }
}

fn voice_input_from_app(state: &crate::app_state::AppState) -> VoiceFaceInput {
    let phase = match state.phase {
        AgentPhase::Idle => FieldFacePhase::Idle,
        AgentPhase::Connecting => FieldFacePhase::Connecting,
        AgentPhase::Listening => FieldFacePhase::Listening,
        AgentPhase::Thinking => FieldFacePhase::Thinking,
        AgentPhase::Speaking => FieldFacePhase::Speaking,
        AgentPhase::Acting => FieldFacePhase::Acting,
        AgentPhase::Error => FieldFacePhase::Error,
    };
    #[expect(
        clippy::cast_possible_truncation,
        reason = "normalized audio levels in [0.0, 1.0] fit cleanly in f32"
    )]
    VoiceFaceInput {
        phase,
        mic_closed: state.mic_closed,
        mic_level: state.mic_level as f32,
        out_level: state.out_level as f32,
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri injects State by value"
)]
pub(crate) fn writer_state(bridge: State<'_, WriterBridge>) -> WriterUiSnapshot {
    let overlay = writer_overlay::latest_snapshot();
    if !matches!(overlay.mode, friday_core::writer::WriterMode::Hidden)
        || overlay.field_face.visible
    {
        overlay
    } else {
        bridge.service.snapshot_ui()
    }
}

#[tauri::command]
pub(crate) async fn writer_submit(
    app: AppHandle,
    bridge: State<'_, WriterBridge>,
    instruction: String,
    dictated: bool,
    guess_if_empty: bool,
) -> Result<(), String> {
    bridge.set_draft(String::new());
    writer_overlay::hand_back_focus(&app).await;
    bridge
        .service
        .submit_edit(&instruction, dictated, guess_if_empty)
        .await
        .map(|_| ())
        .map_err(|err| err.to_string())
}

#[tauri::command]
pub(crate) async fn writer_cancel(
    app: AppHandle,
    bridge: State<'_, WriterBridge>,
) -> Result<(), String> {
    bridge.set_draft(String::new());
    bridge.service.cancel();
    writer_overlay::hand_back_focus(&app).await;
    Ok(())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri injects State by value"
)]
pub(crate) fn writer_dictate_cancel(bridge: State<'_, WriterBridge>) {
    bridge.service.dictate_discarded();
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri injects State by value"
)]
pub(crate) fn writer_draft_changed(bridge: State<'_, WriterBridge>, draft: String) {
    bridge.set_draft(draft);
}
