use std::sync::{LazyLock, Mutex, PoisonError};

use friday_core::log::Log;
use friday_core::writer::{UiRect, WriterMode, WriterUiSnapshot};
#[cfg(not(target_os = "linux"))]
use tauri::PhysicalPosition;
use tauri::webview::PageLoadEvent;
use tauri::{
    AppHandle, Emitter, LogicalSize, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder,
};

pub(crate) const WRITER_LABEL: &str = "writer";
pub(crate) const FIELD_FACE_LABEL: &str = "field-face";

const STAGE_INSET: f64 = 6.0;
const EDIT_WIDTH: f64 = 320.0 + 2.0 * STAGE_INSET;
const CLARIFY_WIDTH: f64 = 340.0 + 2.0 * STAGE_INSET;
const EDIT_HEIGHT: f64 = 62.0 + 2.0 * STAGE_INSET;
const CLARIFY_HEIGHT: f64 = 190.0 + 60.0 + 2.0 * STAGE_INSET;
const THINKING_WIDTH: f64 = 34.0 + 2.0 * STAGE_INSET;
const CHIP_WIDTH: f64 = 320.0;
const CHIP_HEIGHT: f64 = 32.0 + 2.0 * STAGE_INSET;
const FACE_WIDTH: f64 = 28.0;
const FACE_HEIGHT: f64 = 18.0;

static LATEST_SNAPSHOT: LazyLock<Mutex<WriterUiSnapshot>> =
    LazyLock::new(|| Mutex::new(WriterUiSnapshot::default()));

pub(crate) fn latest_snapshot() -> WriterUiSnapshot {
    LATEST_SNAPSHOT
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone()
}

pub(crate) fn sync(app: &AppHandle, snapshot: &WriterUiSnapshot) {
    *LATEST_SNAPSHOT
        .lock()
        .unwrap_or_else(PoisonError::into_inner) = snapshot.clone();
    let handle = app.clone();
    let owned = snapshot.clone();
    let _scheduled = app.run_on_main_thread(move || {
        let bar_rect = sync_writer_window(&handle, &owned);
        sync_field_face_window(&handle, &owned, bar_rect);
        if let Err(err) = handle.emit("writer-state", &owned) {
            Log::write(&format!("writer: emit writer-state failed: {err}"));
        }
    });
}

#[cfg_attr(
    not(windows),
    expect(
        clippy::unused_async,
        reason = "only Windows waits for the old window to come back"
    )
)]
pub(crate) async fn hand_back_focus(app: &AppHandle) {
    if let Some(win) = app.get_webview_window(WRITER_LABEL) {
        let _hidden = win.hide();
    }
    #[cfg(windows)]
    foreground::restore().await;
}

#[cfg(windows)]
mod foreground {
    use std::ffi::c_void;
    use std::sync::atomic::{AtomicPtr, Ordering};
    use std::time::Duration;

    use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, SetForegroundWindow};

    static PREVIOUS: AtomicPtr<c_void> = AtomicPtr::new(std::ptr::null_mut());

    fn front() -> *mut c_void {
        // SAFETY: [FFI contract] GetForegroundWindow has no preconditions.
        unsafe { GetForegroundWindow() }
    }

    pub(super) fn remember(own: *mut c_void) {
        let front = front();
        if !front.is_null() && front != own {
            PREVIOUS.store(front, Ordering::Relaxed);
        }
    }

    fn raise_previous() -> bool {
        let previous = PREVIOUS.load(Ordering::Relaxed);
        if previous.is_null() {
            return false;
        }
        // SAFETY: [FFI contract] A stale HWND is rejected by the OS; Friday is in front, so it may hand over.
        let _raised = unsafe { SetForegroundWindow(previous) };
        true
    }

    fn previous_in_front() -> bool {
        front() == PREVIOUS.load(Ordering::Relaxed)
    }

    pub(super) async fn restore() {
        if !raise_previous() {
            return;
        }
        for _ in 0..50 {
            if previous_in_front() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }
}

#[cfg(any(target_os = "linux", windows))]
pub(crate) fn close_all(app: &AppHandle) {
    let handle = app.clone();
    let _scheduled = app.run_on_main_thread(move || {
        for label in [WRITER_LABEL, FIELD_FACE_LABEL] {
            if let Some(win) = handle.get_webview_window(label) {
                let _closed = win.close();
            }
        }
    });
}

fn sync_writer_window(app: &AppHandle, snapshot: &WriterUiSnapshot) -> Option<UiRect> {
    let (width, height, interactive, focus_kb) = match &snapshot.mode {
        WriterMode::Hidden => {
            if let Some(win) = app.get_webview_window(WRITER_LABEL) {
                let _hidden = win.hide();
            }
            return None;
        }
        WriterMode::Edit {
            clarify_question, ..
        } => (
            if clarify_question.is_some() {
                CLARIFY_WIDTH
            } else {
                EDIT_WIDTH
            },
            if clarify_question.is_some() {
                CLARIFY_HEIGHT
            } else {
                EDIT_HEIGHT
            },
            true,
            true,
        ),
        WriterMode::Thinking => (THINKING_WIDTH, CHIP_HEIGHT, true, false),
        WriterMode::Status { .. } => (CHIP_WIDTH, CHIP_HEIGHT, false, false),
    };
    let (x, y) = resolve_writer_origin(snapshot.anchor, width, height);
    let win = match ensure_window(app, WRITER_LABEL, "index.html?view=writer", width, height) {
        Ok(win) => win,
        Err(err) => {
            Log::write(&format!("writer: open overlay failed: {err}"));
            return None;
        }
    };
    configure_floating(&win, x, y, width, height, interactive, focus_kb);
    let _shown = win.show();
    Some(UiRect {
        x: x + STAGE_INSET,
        y: y + STAGE_INSET,
        width: width - 2.0 * STAGE_INSET,
        height: height - 2.0 * STAGE_INSET,
    })
}

fn sync_field_face_window(app: &AppHandle, snapshot: &WriterUiSnapshot, bar_rect: Option<UiRect>) {
    if !snapshot.field_face.visible {
        if let Some(win) = app.get_webview_window(FIELD_FACE_LABEL) {
            let _hidden = win.hide();
        }
        return;
    }
    let anchor = if matches!(snapshot.mode, WriterMode::Edit { .. }) {
        bar_rect.or(snapshot.field_face.anchor)
    } else {
        snapshot.field_face.anchor
    };
    let (x, y) = resolve_face_origin(anchor);
    let win = match ensure_window(
        app,
        FIELD_FACE_LABEL,
        "index.html?view=field-face",
        FACE_WIDTH,
        FACE_HEIGHT,
    ) {
        Ok(win) => win,
        Err(err) => {
            Log::write(&format!("writer: open field face failed: {err}"));
            return;
        }
    };
    configure_floating(&win, x, y, FACE_WIDTH, FACE_HEIGHT, false, false);
    let _shown = win.show();
}

pub(crate) fn ensure_window(
    app: &AppHandle,
    label: &str,
    url: &str,
    width: f64,
    height: f64,
) -> tauri::Result<WebviewWindow> {
    if let Some(existing) = app.get_webview_window(label) {
        return Ok(existing);
    }
    let load_app = app.clone();
    let builder = WebviewWindowBuilder::new(app, label, WebviewUrl::App(url.into()))
        .title(format!("Friday {label}"))
        .inner_size(width, height)
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false)
        .visible(false)
        .on_page_load(move |_window, payload| {
            if payload.event() == PageLoadEvent::Finished {
                crate::bridge::emit_current_state(&load_app);
                let _emitted = load_app.emit("writer-state", latest_snapshot());
            }
        });
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = crate::island::webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let win = builder.build()?;
    init_layer_shell(&win, &format!("friday-{label}"));
    Ok(win)
}

#[cfg(target_os = "linux")]
fn init_layer_shell(win: &WebviewWindow, namespace: &str) {
    use gtk_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
    friday_platform_linux::capture_visibility::register_excluded_layer(namespace);
    if let Ok(gtk_win) = win.gtk_window()
        && gtk_layer_shell::is_supported()
    {
        gtk_win.init_layer_shell();
        gtk_win.set_layer(Layer::Overlay);
        gtk_win.set_namespace(namespace);
        gtk_win.set_keyboard_mode(KeyboardMode::None);
        gtk_win.set_anchor(Edge::Top, true);
        gtk_win.set_anchor(Edge::Left, true);
    }
}

#[cfg(not(target_os = "linux"))]
fn init_layer_shell(_win: &WebviewWindow, _namespace: &str) {}

pub(crate) fn configure_floating(
    win: &WebviewWindow,
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    interactive: bool,
    focus_keyboard: bool,
) {
    #[cfg(target_os = "linux")]
    {
        use gtk::cairo::Region;
        use gtk::prelude::WidgetExt;
        use gtk_layer_shell::{Edge, KeyboardMode, LayerShell};
        let _sized = win.set_size(LogicalSize::new(width, height));
        if let Ok(gtk_win) = win.gtk_window() {
            if gtk_layer_shell::is_supported() {
                #[expect(
                    clippy::cast_possible_truncation,
                    reason = "screen coordinates fit in i32 layer-shell margins"
                )]
                {
                    let margin = |value: f64| {
                        let rounded = value.round() as i32;
                        if matches!(
                            win.label(),
                            crate::cursor_halo::LABEL | crate::island_hoop::LABEL
                        ) {
                            rounded
                        } else {
                            rounded.max(4)
                        }
                    };
                    gtk_win.set_layer_shell_margin(Edge::Left, margin(x));
                    gtk_win.set_layer_shell_margin(Edge::Top, margin(y));
                }
                gtk_win.set_keyboard_mode(if focus_keyboard {
                    KeyboardMode::OnDemand
                } else {
                    KeyboardMode::None
                });
            }
            if interactive {
                gtk_win.input_shape_combine_region(None);
            } else {
                gtk_win.input_shape_combine_region(Some(&Region::create()));
            }
        }
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _sized = win.set_size(LogicalSize::new(width, height));
        let _pos = win.set_position(PhysicalPosition::new(x, y));
        let _focusable = win.set_focusable(focus_keyboard);
        let _click = win.set_ignore_cursor_events(!interactive);
        if focus_keyboard {
            #[cfg(windows)]
            if let Ok(hwnd) = win.hwnd() {
                foreground::remember(hwnd.0);
            }
            let _focused = win.set_focus();
        }
    }
}

fn resolve_writer_origin(anchor: Option<UiRect>, width: f64, height: f64) -> (f64, f64) {
    match anchor {
        Some(rect) => {
            let panel_height = height - 2.0 * STAGE_INSET;
            let above = rect.y - panel_height - 5.0;
            let y = if above >= 4.0 {
                above
            } else {
                rect.y + rect.height + 5.0
            };
            (rect.x.max(4.0) - STAGE_INSET, y - STAGE_INSET)
        }
        None => ((1920.0 - width) / 2.0, 140.0),
    }
}

fn resolve_face_origin(anchor: Option<UiRect>) -> (f64, f64) {
    match anchor {
        Some(rect) => {
            let line = rect.height.min(30.0);
            (
                (rect.x - FACE_WIDTH - 5.0).max(2.0),
                (rect.y + line / 2.0 - FACE_HEIGHT / 2.0).max(4.0),
            )
        }
        None => (700.0, 220.0),
    }
}
