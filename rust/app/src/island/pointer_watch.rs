use std::time::Duration;

use friday_core::log::Log;
use tauri::{Emitter, Manager, PhysicalPosition, WebviewWindow};

use super::HitRect;

const POLL: Duration = Duration::from_millis(33);

/// Windows cannot give a window a clickable shape, so the whole window lets
/// clicks through and is switched back on while the pointer is over a `HitRect`.
/// The page hears `island-pointer` too, so hover does not depend on `WebView2`
/// noticing the pointer enter a window that was letting clicks through.
pub(super) fn place(window: &WebviewWindow) -> tauri::Result<()> {
    if let Some(monitor) = window.primary_monitor()? {
        let free = f64::from(monitor.size().width) - f64::from(window.outer_size()?.width);
        let x = f64::from(monitor.position().x) + free / 2.0;
        window.set_position(PhysicalPosition::new(x, f64::from(monitor.position().y)))?;
    }
    window.set_ignore_cursor_events(true)?;
    let watched = window.clone();
    std::thread::spawn(move || {
        let mut over = false;
        let mut failing = false;
        loop {
            std::thread::sleep(POLL);
            if watched.get_webview_window(watched.label()).is_none() {
                return;
            }
            let now = match pointer_over(&watched) {
                Ok(now) => now,
                Err(error) => {
                    if !failing {
                        Log::write(&format!(
                            "island: pointer watch for {}: {error}",
                            watched.label()
                        ));
                    }
                    failing = true;
                    continue;
                }
            };
            failing = false;
            if now != over && watched.set_ignore_cursor_events(!now).is_ok() {
                over = now;
                let _sent = watched.emit_to(watched.label(), "island-pointer", now);
            }
        }
    });
    Ok(())
}

#[expect(
    clippy::unnecessary_wraps,
    reason = "same signature as the Linux island, whose call can fail"
)]
pub(super) fn set_interactive(_window: &WebviewWindow, _rects: Vec<HitRect>) -> tauri::Result<()> {
    Ok(())
}

pub(super) fn set_keyboard_focus(window: &WebviewWindow, focus: bool) -> tauri::Result<()> {
    window.set_focusable(focus)?;
    if focus {
        window.set_focus()?;
    }
    Ok(())
}

fn pointer_over(window: &WebviewWindow) -> tauri::Result<bool> {
    let pointer = window.cursor_position()?;
    let origin = window.outer_position()?;
    let scale = window.scale_factor()?;
    let x = (pointer.x - f64::from(origin.x)) / scale;
    let y = (pointer.y - f64::from(origin.y)) / scale;
    Ok(super::contains_point(window, x, y))
}
