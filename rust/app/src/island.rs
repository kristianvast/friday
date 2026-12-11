#[cfg(target_os = "linux")]
#[path = "island/layer_shell.rs"]
mod system;
#[cfg(not(target_os = "linux"))]
#[path = "island/pointer_watch.rs"]
mod system;

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use friday_core::log::Log;
use friday_core::settings::Settings;
use serde::Deserialize;
use tauri::webview::PageLoadEvent;
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};

use crate::bridge::{self, IslandInboundCommand};
use crate::island_head_windows::IslandHeadManager;
use crate::island_heads::{DropEdge, DropPlacement, ScreenRect};
use crate::island_hoop::{self, HoopCommand};
use crate::island_placement::{
    IslandEnv, IslandRuntimeState, IslandWindowFrame, MonitorInfo, default_placement,
    docked_startup_frame, load_placement, normalize_placement, resolve_display, save_placement,
};

pub(crate) const LABEL: &str = "island";
const WIDTH: f64 = 720.0;
const HEIGHT: f64 = 680.0;

#[derive(Default)]
struct Hits(Mutex<HashMap<String, Vec<HitRect>>>);

#[derive(Default)]
struct IslandFocus {
    composer_open: AtomicBool,
    initial_state_synced: AtomicBool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
pub(crate) struct HitRect {
    pub(crate) x: i32,
    pub(crate) y: i32,
    pub(crate) width: i32,
    pub(crate) height: i32,
}

#[cfg(not(target_os = "linux"))]
impl HitRect {
    pub(crate) fn contains(self, x: f64, y: f64) -> bool {
        let (left, top) = (f64::from(self.x), f64::from(self.y));
        x >= left
            && y >= top
            && x < left + f64::from(self.width)
            && y < top + f64::from(self.height)
    }
}

pub(crate) fn webview_data_dir() -> Option<PathBuf> {
    let home = std::env::var_os("FRIDAY_HOME").filter(|value| !value.is_empty())?;
    Some(PathBuf::from(home).join("webview"))
}

pub(crate) fn open(app: &AppHandle) -> tauri::Result<WebviewWindow> {
    if app.try_state::<Hits>().is_none() {
        app.manage(Hits::default());
    }
    if app.try_state::<IslandFocus>().is_none() {
        app.manage(IslandFocus::default());
    }
    let page_load_app = app.clone();
    let builder = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("index.html".into()))
        .title("Friday")
        .inner_size(WIDTH, HEIGHT)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false)
        .focusable(false)
        .visible(false)
        .on_page_load(move |_window, payload| {
            if payload.event() == PageLoadEvent::Finished {
                bridge::emit_current_state(&page_load_app);
            }
        });
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let window = builder.build()?;
    let focus_app = app.clone();
    window.on_window_event(move |event| {
        if let WindowEvent::Focused(false) = event
            && let Some(focus) = focus_app.try_state::<IslandFocus>()
            && focus.composer_open.load(Ordering::Acquire)
        {
            Log::write("island: lost focus while composer open; closing composer");
            bridge::send_island_command(
                &focus_app,
                &IslandInboundCommand::CloseCompose {
                    dismiss_viewed_finished: Some(true),
                },
            );
        }
    });

    let displays = system::list_displays(&window);
    let placement = app.try_state::<Arc<Settings>>().map_or_else(
        || {
            let id = resolve_display(&displays, "")
                .map_or_else(|| "primary".to_owned(), |d| d.id.clone());
            default_placement(&id)
        },
        |s| load_placement(s.inner(), &displays),
    );
    if let Some(runtime) = app.try_state::<IslandRuntimeState>() {
        runtime.set_displays(displays.clone());
        runtime.set_placement(placement.clone());
    } else {
        app.manage(IslandRuntimeState::new(placement.clone(), displays.clone()));
    }
    let startup_frame = resolve_display(&displays, &placement.screen_id)
        .map(|d| docked_startup_frame(&placement, d, WIDTH, HEIGHT));
    system::place(&window, startup_frame.as_ref())?;
    window.show()?;
    Ok(window)
}

pub(crate) fn open_head(
    app: &AppHandle,
    label: &str,
    frame: ScreenRect,
) -> tauri::Result<WebviewWindow> {
    if app.try_state::<Hits>().is_none() {
        app.manage(Hits::default());
    }
    let builder = WebviewWindowBuilder::new(app, label, WebviewUrl::App("index.html".into()))
        .title("Friday Agent")
        .inner_size(WIDTH, HEIGHT)
        .position(frame.x, frame.y)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false)
        .focusable(false)
        .visible(false);
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let window = builder.build()?;
    system::place(&window, None)?;
    window.show()?;
    Ok(window)
}

pub(crate) fn set_composer_focus(app: &AppHandle, open: bool) {
    if let Some(focus) = app.try_state::<IslandFocus>() {
        let prev = focus.composer_open.swap(open, Ordering::AcqRel);
        if prev == open {
            return;
        }
    }
    let Some(window) = app.get_webview_window(LABEL) else {
        return;
    };
    if let Err(err) = system::set_keyboard_focus(&window, open) {
        Log::write(&format!("island: set_keyboard_focus({open}) failed: {err}"));
    }
}

pub(crate) fn interactive_rects(window: &WebviewWindow) -> Vec<HitRect> {
    let Some(hits) = window.try_state::<Hits>() else {
        return Vec::new();
    };
    hits.0
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .get(window.label())
        .cloned()
        .unwrap_or_default()
}

#[cfg(not(target_os = "linux"))]
pub(crate) fn contains_point(window: &WebviewWindow, x: f64, y: f64) -> bool {
    let Some(hits) = window.try_state::<Hits>() else {
        return false;
    };
    let hits = hits.0.lock().unwrap_or_else(PoisonError::into_inner);
    hits.get(window.label())
        .is_some_and(|rects| rects.iter().any(|rect| rect.contains(x, y)))
}

pub(crate) fn current_placement(app: &AppHandle) -> DropPlacement {
    app.try_state::<IslandRuntimeState>()
        .map_or_else(|| default_placement("primary"), |s| s.placement())
}

pub(crate) fn current_display(app: &AppHandle) -> Option<MonitorInfo> {
    app.try_state::<IslandRuntimeState>()
        .and_then(|s| s.current_display())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn set_interactive(window: WebviewWindow, rects: Vec<HitRect>) -> Result<(), String> {
    if window.label() == LABEL
        && let Some(focus) = window.try_state::<IslandFocus>()
        && !focus.initial_state_synced.swap(true, Ordering::AcqRel)
    {
        bridge::emit_current_state(window.app_handle());
    }
    if let Some(hits) = window.try_state::<Hits>() {
        hits.0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .insert(window.label().to_owned(), rects.clone());
    }
    system::set_interactive(&window, rects).map_err(|error| error.to_string())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn island_get_env(window: WebviewWindow) -> IslandEnv {
    let displays = system::list_displays(&window);
    let placement = if let Some(runtime) = window.try_state::<IslandRuntimeState>() {
        runtime.set_displays(displays.clone());
        let p = runtime.placement();
        let edge_str = match p.edge {
            DropEdge::Left => "left",
            DropEdge::Right => "right",
            DropEdge::Top => "top",
        };
        let normalized = normalize_placement(edge_str, p.fraction, &p.screen_id, &displays);
        runtime.set_placement(normalized.clone());
        normalized
    } else if let Some(settings) = window.try_state::<Arc<Settings>>() {
        load_placement(settings.inner(), &displays)
    } else {
        let id =
            resolve_display(&displays, "").map_or_else(|| "primary".to_owned(), |d| d.id.clone());
        default_placement(&id)
    };
    IslandEnv {
        placement,
        displays,
        reduce_motion: system::reduce_motion(),
        overlay_mode: system::OVERLAY_MODE,
    }
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn island_set_frame(
    window: WebviewWindow,
    frame: IslandWindowFrame,
) -> Result<(), String> {
    let displays = window
        .try_state::<IslandRuntimeState>()
        .map(|s| s.displays())
        .filter(|d| !d.is_empty())
        .unwrap_or_else(|| system::list_displays(&window));
    system::apply_frame(&window, frame, displays).map_err(|e| e.to_string())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn island_save_placement(
    window: WebviewWindow,
    placement: DropPlacement,
) -> DropPlacement {
    let displays = window
        .try_state::<IslandRuntimeState>()
        .map(|s| s.displays())
        .unwrap_or_default();
    let edge_str = match placement.edge {
        DropEdge::Left => "left",
        DropEdge::Right => "right",
        DropEdge::Top => "top",
    };
    let normalized = normalize_placement(
        edge_str,
        placement.fraction,
        &placement.screen_id,
        &displays,
    );
    if let Some(runtime) = window.try_state::<IslandRuntimeState>() {
        runtime.set_placement(normalized.clone());
    }
    if let Some(settings) = window.try_state::<Arc<Settings>>() {
        save_placement(settings.inner(), &normalized);
    }
    if let Some(heads) = window.try_state::<Arc<IslandHeadManager>>() {
        heads.reposition_heads();
    }
    normalized
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn island_pointer_grab(window: WebviewWindow, grabbed: bool) -> Result<(), String> {
    system::set_pointer_grab(&window, grabbed).map_err(|e| e.to_string())
}

#[tauri::command]
#[expect(
    clippy::needless_pass_by_value,
    reason = "Tauri hands command arguments over by value"
)]
pub(crate) fn island_hoop_command(window: WebviewWindow, command: HoopCommand) {
    let displays = window
        .try_state::<IslandRuntimeState>()
        .map(|s| s.displays())
        .filter(|d| !d.is_empty())
        .unwrap_or_else(|| system::list_displays(&window));
    island_hoop::handle_command(window.app_handle(), command, &displays);
}
