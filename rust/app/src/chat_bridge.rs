use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};

use friday_core::account::Account;
use friday_core::chat::{ChatService, ChatSnapshot, DropProjectContext};
use friday_core::home::FridayHome;
use friday_core::log::Log;
use friday_core::memory::Memory;
use friday_core::model::Vertex;
use friday_core::provider::Provider;
use friday_core::settings::Settings;
use serde_json::json;
use tauri::async_runtime::JoinHandle;
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};

use crate::app_state::{AppStateStore, ChatLine, DropChatKind};
use crate::bridge;
use crate::island_head_windows::IslandHeadManager;

pub(crate) const CHAT_WINDOW_LABEL: &str = "chat";

pub(crate) struct ChatBridge {
    pub(crate) service: Arc<ChatService>,
    pub(crate) active_turns: Mutex<HashMap<String, JoinHandle<()>>>,
}

impl std::fmt::Debug for ChatBridge {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ChatBridge").finish_non_exhaustive()
    }
}

pub(crate) fn init(
    app: &AppHandle,
    home: &FridayHome,
    settings: &Arc<Settings>,
    account: &Arc<Account>,
) -> std::io::Result<()> {
    let provider = Arc::new(
        Provider::from_home(home, Some(Arc::clone(account))).map_err(std::io::Error::other)?,
    );
    let vertex = Vertex::new(provider);
    let memory = Arc::new(Memory::new(home.path()));
    let service = Arc::new(ChatService::new(
        home.clone(),
        Arc::clone(settings),
        vertex,
        memory,
        None,
    ));
    let mut rx = service.subscribe();
    let watch_app = app.clone();
    tauri::async_runtime::spawn(async move {
        while rx.changed().await.is_ok() {
            let snap = rx.borrow_and_update().clone();
            mirror_snapshot(&watch_app, &snap);
        }
    });
    app.manage(ChatBridge {
        service,
        active_turns: Mutex::new(HashMap::new()),
    });
    Ok(())
}

fn mirror_snapshot(app: &AppHandle, snap: &ChatSnapshot) {
    let Some(store) = app.try_state::<AppStateStore>() else {
        return;
    };
    let mut lines: Vec<ChatLine> = snap
        .lines()
        .into_iter()
        .map(|l| ChatLine {
            id: l.id,
            from_user: l.from_user,
            text: l.text,
        })
        .collect();
    if let Some(failure) = &snap.failure
        && !snap.replying
    {
        lines.push(ChatLine {
            id: format!("err-{}", snap.chat.id),
            from_user: false,
            text: failure.clone(),
        });
    }
    let next = store.update(|state| {
        state.chat = lines;
        state.chat_replying = snap.replying;
        state.chat_streaming = snap.streaming;
        state.chat_action.clone_from(&snap.action);
    });
    bridge::emit_state(app, &next);
    if !snap.replying {
        let _emitted = app.emit("chat-store-updated", json!({ "chatId": snap.chat.id }));
    }
}

pub(crate) fn handle_drop_send(
    app: &AppHandle,
    text: &str,
    kind: Option<DropChatKind>,
    project_path: Option<&str>,
) {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return;
    }
    if let Some(agent_kind) = kind {
        let casual = agent_kind == DropChatKind::Casual;
        if let Some(heads) = app.try_state::<Arc<IslandHeadManager>>() {
            heads.subagents.direct(
                trimmed.to_owned(),
                casual,
                project_path.map(str::to_owned),
                false,
            );
            return;
        }
        Log::write(&format!(
            "chat: agent hand-off ({agent_kind:?}) unavailable: subagents manager not initialized"
        ));
        return;
    }

    let Some(chat) = app.try_state::<ChatBridge>() else {
        return;
    };
    let project = project_path.filter(|p| !p.trim().is_empty()).map(|p| {
        let title = Path::new(p)
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or(p)
            .to_owned();
        DropProjectContext {
            title,
            path: p.to_owned(),
        }
    });
    chat.service.set_drop_project(project);
    let service = Arc::clone(&chat.service);
    let message = trimmed.to_owned();
    tauri::async_runtime::spawn(async move {
        let _snap = service.send_and_wait(&message, true).await;
    });
}

pub(crate) fn handle_drop_new(app: &AppHandle) {
    let Some(chat) = app.try_state::<ChatBridge>() else {
        return;
    };
    cancel_all_turns(&chat);
    let transcript = chat.service.new_chat();
    if let Some(text) = transcript {
        let service = Arc::clone(&chat.service);
        tauri::async_runtime::spawn(async move {
            service.consolidate_transcript(&text).await;
        });
    }
    if let Some(store) = app.try_state::<AppStateStore>() {
        let next = store.update(|s| {
            s.chat.clear();
            s.chat_replying = false;
            s.chat_streaming = false;
            s.chat_action.clear();
        });
        bridge::emit_state(app, &next);
    }
    let _emitted = app.emit("chat-store-updated", json!({}));
}

pub(crate) fn open_chat(app: &AppHandle) {
    let launched = friday_core::subagents::desk_locate::installed_location().is_some_and(|chat| {
        match std::process::Command::new(&chat.executable).spawn() {
            Ok(mut child) => {
                std::thread::spawn(move || {
                    let _exit = child.wait();
                });
                true
            }
            Err(err) => {
                Log::write(&format!("chat: could not open Friday Chat: {err}"));
                false
            }
        }
    });
    if !launched {
        open_chat_window(app);
    }
}

pub(crate) fn open_chat_window(app: &AppHandle) {
    if let Some(existing) = app.get_webview_window(CHAT_WINDOW_LABEL) {
        let _u = existing.unminimize();
        let _s = existing.show();
        let _f = existing.set_focus();
        return;
    }
    let builder = WebviewWindowBuilder::new(
        app,
        CHAT_WINDOW_LABEL,
        WebviewUrl::App("index.html?view=chat".into()),
    )
    .title("Friday Chat")
    .inner_size(820.0, 640.0)
    .min_inner_size(520.0, 440.0)
    .resizable(true)
    .decorations(true)
    .focused(true);
    #[cfg(not(target_os = "macos"))]
    let builder = if let Some(dir) = crate::island::webview_data_dir() {
        builder.data_directory(dir)
    } else {
        builder
    };
    match builder.build() {
        Ok(win) => {
            crate::tray::set_window_icon(&win);
            let _f = win.set_focus();
        }
        Err(err) => Log::write(&format!("chat: failed to open chat window: {err}")),
    }
}

pub(crate) fn cancel_all_turns(chat: &ChatBridge) {
    let mut guard = chat
        .active_turns
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    for (_, handle) in guard.drain() {
        handle.abort();
    }
}
