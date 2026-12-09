use std::collections::BTreeMap;

use friday_core::log::Log;
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Listener, Manager};

use crate::app_state::{AppState, AppStateStore, DropAction, DropChatKind, PromptReplyMode};
use crate::{chat_bridge, dashboard, island};

#[derive(Debug, Clone, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
#[expect(
    dead_code,
    reason = "all inbound island-command variants from the UI contract are defined up front"
)]
pub(crate) enum IslandInboundCommand {
    OpenCompose {
        #[serde(skip_serializing_if = "Option::is_none")]
        focus: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        for_prompt: Option<bool>,
        #[serde(skip_serializing_if = "Option::is_none")]
        prompt_id: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        draft: Option<String>,
    },
    CloseCompose {
        #[serde(skip_serializing_if = "Option::is_none")]
        dismiss_viewed_finished: Option<bool>,
    },
    OpenPrompt {
        prompt_id: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        focus: Option<bool>,
    },
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct IslandActionPayload {
    action: DropAction,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DropChatSendPayload {
    text: String,
    kind: Option<DropChatKind>,
    project_path: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DropChatKindPayload {
    kind: Option<DropChatKind>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DropChatClosedPayload {
    dismiss_viewed_finished: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DropProjectPickPayload {
    path: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DropProjectCreatePayload {
    name: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PromptAnswerPayload {
    selected: Vec<String>,
    text: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PromptSubmissionPayload {
    #[serde(rename = "itemID")]
    item_id: String,
    mode: PromptReplyMode,
    answers: BTreeMap<String, PromptAnswerPayload>,
    text: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PromptIdPayload {
    id: String,
}

pub(crate) fn emit_state(app: &AppHandle, state: &AppState) {
    if let Err(err) = app.emit_to("island", "app-state", state) {
        Log::write(&format!("bridge: failed to emit app-state: {err}"));
    }
}

pub(crate) fn emit_current_state(app: &AppHandle) {
    if let Some(store) = app.try_state::<AppStateStore>() {
        emit_state(app, &store.snapshot());
    }
}

pub(crate) fn send_island_command(app: &AppHandle, command: &IslandInboundCommand) {
    match command {
        IslandInboundCommand::OpenCompose { focus, .. }
        | IslandInboundCommand::OpenPrompt { focus, .. } => {
            if focus.unwrap_or(true) {
                island::set_composer_focus(app, true);
            }
        }
        IslandInboundCommand::CloseCompose { .. } => {
            island::set_composer_focus(app, false);
        }
    }
    if let Err(err) = app.emit("island-command", command) {
        Log::write(&format!("bridge: failed to emit island-command: {err}"));
    }
}

pub(crate) fn install_listeners(app: &AppHandle) {
    let handle = app.clone();
    app.listen("island-pressed", move |_| {
        Log::write("bridge: outbound island-pressed");
        if let Some(store) = handle.try_state::<AppStateStore>()
            && store.snapshot().has_active_notification_prompt()
        {
            island::set_composer_focus(&handle, true);
        }
    });

    let handle = app.clone();
    app.listen("island-action", move |event| {
        match serde_json::from_str::<IslandActionPayload>(event.payload()) {
            Ok(payload) => {
                Log::write(&format!(
                    "bridge: outbound island-action ({:?})",
                    payload.action
                ));
                if payload.action == DropAction::Chat {
                    island::set_composer_focus(&handle, true);
                } else if payload.action == DropAction::Dashboard {
                    dashboard::open_dashboard_window(&handle, None);
                }
            }
            Err(err) => Log::write(&format!("bridge: invalid island-action payload: {err}")),
        }
    });

    let handle = app.clone();
    app.listen("island-dismiss-nudge", move |_| {
        Log::write("bridge: outbound island-dismiss-nudge");
        if let Some(store) = handle.try_state::<AppStateStore>() {
            let next = store.update(|s| s.nudge.clear());
            emit_state(&handle, &next);
        }
    });

    let handle = app.clone();
    app.listen(
        "drop-chat-closed",
        move |event| match serde_json::from_str::<DropChatClosedPayload>(event.payload()) {
            Ok(payload) => {
                Log::write(&format!(
                    "bridge: outbound drop-chat-closed (dismiss_viewed_finished={})",
                    payload.dismiss_viewed_finished
                ));
                island::set_composer_focus(&handle, false);
            }
            Err(err) => Log::write(&format!("bridge: invalid drop-chat-closed payload: {err}")),
        },
    );

    let handle = app.clone();
    app.listen(
        "drop-chat-kind-changed",
        move |event| match serde_json::from_str::<DropChatKindPayload>(event.payload()) {
            Ok(payload) => {
                Log::write(&format!(
                    "bridge: outbound drop-chat-kind-changed ({:?})",
                    payload.kind
                ));
                if let Some(store) = handle.try_state::<AppStateStore>() {
                    let next = store.update(|s| s.drop_chat_kind = payload.kind);
                    emit_state(&handle, &next);
                }
            }
            Err(err) => {
                Log::write(&format!(
                    "bridge: invalid drop-chat-kind-changed payload: {err}"
                ));
            }
        },
    );

    let handle = app.clone();
    app.listen(
        "drop-project-pick",
        move |event| match serde_json::from_str::<DropProjectPickPayload>(event.payload()) {
            Ok(payload) => {
                Log::write(&format!(
                    "bridge: outbound drop-project-pick (len={})",
                    payload.path.len()
                ));
                if let Some(store) = handle.try_state::<AppStateStore>() {
                    let next = store.update(|s| {
                        s.drop_project_path = Some(payload.path);
                        s.project_picker_open = false;
                    });
                    emit_state(&handle, &next);
                }
            }
            Err(err) => Log::write(&format!("bridge: invalid drop-project-pick payload: {err}")),
        },
    );

    install_log_only_listeners(app);
}

fn install_log_only_listeners(app: &AppHandle) {
    let handle = app.clone();
    app.listen("drop-chat-send", move |event| {
        match serde_json::from_str::<DropChatSendPayload>(event.payload()) {
            Ok(p) => {
                Log::write(&format!(
                    "bridge: outbound drop-chat-send (len={}, kind={:?}, has_project={})",
                    p.text.len(),
                    p.kind,
                    p.project_path.is_some()
                ));
                chat_bridge::handle_drop_send(&handle, &p.text, p.kind, p.project_path.as_deref());
            }
            Err(err) => Log::write(&format!("bridge: invalid drop-chat-send payload: {err}")),
        }
    });
    let handle = app.clone();
    app.listen("drop-chat-new", move |_| {
        Log::write("bridge: outbound drop-chat-new");
        chat_bridge::handle_drop_new(&handle);
    });
    let handle = app.clone();
    app.listen("drop-chat-open-window", move |_| {
        Log::write("bridge: outbound drop-chat-open-window");
        chat_bridge::open_chat(&handle);
    });
    app.listen("drop-projects-refresh", |_| {
        Log::write("bridge: outbound drop-projects-refresh");
    });
    app.listen("drop-project-create", |event| {
        match serde_json::from_str::<DropProjectCreatePayload>(event.payload()) {
            Ok(p) => Log::write(&format!(
                "bridge: outbound drop-project-create (name_len={})",
                p.name.len()
            )),
            Err(err) => Log::write(&format!(
                "bridge: invalid drop-project-create payload: {err}"
            )),
        }
    });
    app.listen("drop-prompt-submit", |event| {
        match serde_json::from_str::<PromptSubmissionPayload>(event.payload()) {
            Ok(p) => {
                let choices: usize = p
                    .answers
                    .values()
                    .map(|a| a.selected.len() + usize::from(!a.text.is_empty()))
                    .sum();
                Log::write(&format!(
                    "bridge: outbound drop-prompt-submit (item={}, mode={:?}, answers={}, choices={}, text_len={})",
                    p.item_id,
                    p.mode,
                    p.answers.len(),
                    choices,
                    p.text.len()
                ));
            }
            Err(err) => Log::write(&format!("bridge: invalid drop-prompt-submit payload: {err}")),
        }
    });
    for name in [
        "drop-prompt-dismiss",
        "drop-prompt-interact",
        "drop-prompt-leave-unread",
    ] {
        app.listen(name, move |event| {
            match serde_json::from_str::<PromptIdPayload>(event.payload()) {
                Ok(p) => Log::write(&format!("bridge: outbound {name} (id={})", p.id)),
                Err(err) => Log::write(&format!("bridge: invalid {name} payload: {err}")),
            }
        });
    }
}
