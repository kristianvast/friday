use std::collections::HashMap;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_core::log::Log;
use serde::Serialize;
use tauri::{Emitter, LogicalSize, Manager, PhysicalPosition, WebviewWindow};

use super::HitRect;
use crate::app_state::AppStateStore;
use crate::bridge;
use crate::island_heads::ScreenRect;
use crate::island_placement::{
    IslandRuntimeState, IslandWindowFrame, IslandWindowMode, MonitorInfo, resolve_display,
};

const POLL_IDLE: Duration = Duration::from_millis(33);
const POLL_FLIGHT: Duration = Duration::from_millis(16);
const POLL_DRAG: Duration = Duration::from_millis(8);
const POINTER_SCREEN_INTERVAL: Duration = Duration::from_millis(250);
const FULLSCREEN_INTERVAL: Duration = Duration::from_millis(750);

pub(super) const OVERLAY_MODE: &str = "window";

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct DragPointerEvent {
    x: f64,
    y: f64,
    down: bool,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct PointerScreenEvent {
    x: f64,
    y: f64,
    #[serde(rename = "screenID")]
    screen_id: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct FullscreenEvent {
    #[serde(rename = "screenIDs")]
    screen_ids: Vec<String>,
}

#[derive(Debug, Default)]
struct WatchControl {
    mode: Option<IslandWindowMode>,
    grabbed: bool,
    last_size: Option<(i32, i32)>,
}

#[derive(Default)]
struct WatchRegistry(Mutex<HashMap<String, Arc<Mutex<WatchControl>>>>);

fn control_for(window: &WebviewWindow) -> Arc<Mutex<WatchControl>> {
    if window.try_state::<WatchRegistry>().is_none() {
        window.app_handle().manage(WatchRegistry::default());
    }
    let reg = window.state::<WatchRegistry>();
    let mut map = reg.0.lock().unwrap_or_else(PoisonError::into_inner);
    Arc::clone(
        map.entry(window.label().to_owned())
            .or_insert_with(|| Arc::new(Mutex::new(WatchControl::default()))),
    )
}

pub(super) fn reduce_motion() -> bool {
    #[cfg(windows)]
    {
        friday_platform_windows::reduce_motion()
    }
    #[cfg(not(windows))]
    {
        false
    }
}

pub(super) fn list_displays(window: &WebviewWindow) -> Vec<MonitorInfo> {
    let primary = window.primary_monitor().ok().flatten();
    let primary_pos = primary.as_ref().map(|m| (m.position().x, m.position().y));
    let primary_scale = primary.as_ref().map_or(1.0, |m| m.scale_factor().max(0.25));
    let monitors = window.available_monitors().unwrap_or_default();
    if monitors.is_empty() {
        return vec![MonitorInfo {
            id: "primary".to_owned(),
            frame: ScreenRect {
                x: 0.0,
                y: 0.0,
                width: 1440.0,
                height: 900.0,
            },
            work: ScreenRect {
                x: 0.0,
                y: 0.0,
                width: 1440.0,
                height: 852.0,
            },
            scale: 1.0,
            primary: true,
            physical_origin: (0.0, 0.0),
        }];
    }
    let uniform_scale = monitors
        .iter()
        .all(|m| (m.scale_factor() - primary_scale).abs() < 0.01);
    monitors
        .into_iter()
        .enumerate()
        .map(|(idx, m)| {
            let scale = m.scale_factor().max(0.25);
            let origin_scale = if uniform_scale { scale } else { primary_scale };
            let pos = m.position();
            let size = m.size();
            let work = m.work_area();
            let frame_x = f64::from(pos.x) / origin_scale;
            let frame_y = f64::from(pos.y) / origin_scale;
            let frame = ScreenRect {
                x: frame_x,
                y: frame_y,
                width: f64::from(size.width) / scale,
                height: f64::from(size.height) / scale,
            };
            let work_rect = ScreenRect {
                x: frame_x + f64::from(work.position.x - pos.x) / scale,
                y: frame_y + f64::from(work.position.y - pos.y) / scale,
                width: f64::from(work.size.width) / scale,
                height: f64::from(work.size.height) / scale,
            };
            let is_primary =
                primary_pos == Some((pos.x, pos.y)) || (primary_pos.is_none() && idx == 0);
            let id = m
                .name()
                .cloned()
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| format!("monitor-{idx}"));
            MonitorInfo {
                id,
                frame,
                work: work_rect,
                scale,
                primary: is_primary,
                physical_origin: (f64::from(pos.x), f64::from(pos.y)),
            }
        })
        .collect()
}

pub(super) fn place(
    window: &WebviewWindow,
    initial: Option<&IslandWindowFrame>,
) -> tauri::Result<()> {
    let displays = list_displays(window);
    if let Some(frame) = initial {
        apply_frame_sync(window, frame, &displays)?;
    } else if let Some(monitor) = window.primary_monitor()? {
        let free = f64::from(monitor.size().width) - f64::from(window.outer_size()?.width);
        let x = f64::from(monitor.position().x) + free / 2.0;
        window.set_position(PhysicalPosition::new(x, f64::from(monitor.position().y)))?;
    }
    window.set_ignore_cursor_events(true)?;
    let watched = window.clone();
    let control = control_for(window);
    let is_main_island = window.label() == super::LABEL;
    std::thread::spawn(move || {
        watch_loop(&watched, &control, is_main_island);
    });
    Ok(())
}

fn watch_loop(watched: &WebviewWindow, control: &Arc<Mutex<WatchControl>>, is_main_island: bool) {
    let mut over = false;
    let mut failing = false;
    let mut last_pointer_screen = Instant::now();
    let mut last_fullscreen = Instant::now();
    let mut prev_screen_id = String::new();
    let mut prev_fullscreen: Vec<String> = Vec::new();

    loop {
        let (mode, grabbed) = {
            let guard = control.lock().unwrap_or_else(PoisonError::into_inner);
            (
                guard.mode.unwrap_or(IslandWindowMode::Docked),
                guard.grabbed,
            )
        };
        let sleep_dur = if grabbed || mode == IslandWindowMode::Drag {
            POLL_DRAG
        } else if mode == IslandWindowMode::Flight {
            POLL_FLIGHT
        } else {
            POLL_IDLE
        };
        std::thread::sleep(sleep_dur);

        if watched.get_webview_window(watched.label()).is_none() {
            return;
        }

        if grabbed || mode == IslandWindowMode::Drag {
            if !over && watched.set_ignore_cursor_events(false).is_ok() {
                over = true;
            }
            if let Some((lx, ly, down)) = read_drag_pointer(watched) {
                let _sent = watched.emit_to(
                    watched.label(),
                    "island-drag-pointer",
                    DragPointerEvent { x: lx, y: ly, down },
                );
                if !down {
                    control
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .grabbed = false;
                }
            }
            continue;
        }

        if mode == IslandWindowMode::Flight {
            if !over && watched.set_ignore_cursor_events(false).is_ok() {
                over = true;
            }
            continue;
        }

        let now_over = match pointer_over(watched) {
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
        if now_over != over && watched.set_ignore_cursor_events(!now_over).is_ok() {
            over = now_over;
            let _sent = watched.emit_to(watched.label(), "island-pointer", now_over);
        }

        if is_main_island && last_pointer_screen.elapsed() >= POINTER_SCREEN_INTERVAL {
            last_pointer_screen = Instant::now();
            poll_pointer_screen(watched, &mut prev_screen_id);
        }
        if is_main_island && last_fullscreen.elapsed() >= FULLSCREEN_INTERVAL {
            last_fullscreen = Instant::now();
            poll_fullscreen(watched, &mut prev_fullscreen);
        }
    }
}

fn poll_pointer_screen(window: &WebviewWindow, prev_screen_id: &mut String) {
    let Some(runtime) = window.try_state::<IslandRuntimeState>() else {
        return;
    };
    let displays = runtime.displays();
    if displays.len() <= 1 {
        return;
    }
    let Ok(cursor) = window.cursor_position() else {
        return;
    };
    let Some((lx, ly, id)) = physical_to_logical(cursor.x, cursor.y, &displays) else {
        return;
    };
    if id != *prev_screen_id {
        prev_screen_id.clone_from(&id);
        let _sent = window.emit_to(
            window.label(),
            "island-pointer-screen",
            PointerScreenEvent {
                x: lx,
                y: ly,
                screen_id: id,
            },
        );
    }
}

fn poll_fullscreen(window: &WebviewWindow, prev_fullscreen: &mut Vec<String>) {
    #[cfg(windows)]
    let current = friday_platform_windows::fullscreen_display_names();
    #[cfg(not(windows))]
    let current: Vec<String> = Vec::new();
    if current == *prev_fullscreen {
        return;
    }
    prev_fullscreen.clone_from(&current);
    if let Some(runtime) = window.try_state::<IslandRuntimeState>() {
        let on_island = current.contains(&runtime.placement().screen_id);
        if let Some(store) = window.try_state::<AppStateStore>() {
            let next = store.update(|s| s.full_screen_video = on_island);
            bridge::emit_state(window.app_handle(), &next);
        }
    }
    let _sent = window.emit_to(
        window.label(),
        "island-fullscreen",
        FullscreenEvent {
            screen_ids: current,
        },
    );
}

fn read_drag_pointer(window: &WebviewWindow) -> Option<(f64, f64, bool)> {
    #[cfg(windows)]
    let (px, py, down) = friday_platform_windows::pointer_and_primary_button()?;
    #[cfg(not(windows))]
    let (px, py, down) = {
        let pos = window.cursor_position().ok()?;
        (pos.x, pos.y, true)
    };
    let displays = window
        .try_state::<IslandRuntimeState>()
        .map(|s| s.displays())
        .filter(|d| !d.is_empty())
        .unwrap_or_else(|| list_displays(window));
    let (lx, ly, _) = physical_to_logical(px, py, &displays)?;
    Some((lx, ly, down))
}

fn physical_to_logical(px: f64, py: f64, displays: &[MonitorInfo]) -> Option<(f64, f64, String)> {
    let mut best: Option<&MonitorInfo> = None;
    let mut best_dist = f64::INFINITY;
    for d in displays {
        let min_x = d.physical_origin.0;
        let min_y = d.physical_origin.1;
        let max_x = min_x + d.frame.width * d.scale;
        let max_y = min_y + d.frame.height * d.scale;
        let cx = px.clamp(min_x, max_x);
        let cy = py.clamp(min_y, max_y);
        let dist = (px - cx).hypot(py - cy);
        if dist < best_dist {
            best_dist = dist;
            best = Some(d);
        }
    }
    let d = best?;
    let lx = d.frame.x + (px - d.physical_origin.0) / d.scale;
    let ly = d.frame.y + (py - d.physical_origin.1) / d.scale;
    Some((lx, ly, d.id.clone()))
}

pub(super) fn apply_frame(
    window: &WebviewWindow,
    frame: IslandWindowFrame,
    displays: Vec<MonitorInfo>,
) -> tauri::Result<()> {
    let target = window.clone();
    window.run_on_main_thread(move || {
        if let Err(err) = apply_frame_sync(&target, &frame, &displays) {
            Log::write(&format!("island: apply_frame failed: {err}"));
        }
    })
}

fn apply_frame_sync(
    window: &WebviewWindow,
    frame: &IslandWindowFrame,
    displays: &[MonitorInfo],
) -> tauri::Result<()> {
    let control = control_for(window);
    #[expect(
        clippy::cast_possible_truncation,
        reason = "window dimensions are small positive logical sizes"
    )]
    let size_key = (frame.width.round() as i32, frame.height.round() as i32);
    let size_changed = {
        let mut guard = control.lock().unwrap_or_else(PoisonError::into_inner);
        guard.mode = Some(frame.mode);
        let changed = guard.last_size != Some(size_key);
        guard.last_size = Some(size_key);
        changed
    };
    if size_changed {
        window.set_size(LogicalSize::new(
            frame.width.max(16.0),
            frame.height.max(16.0),
        ))?;
    }
    let (px, py) = if let Some(d) = resolve_display(displays, &frame.screen_id) {
        (
            d.physical_origin.0 + (frame.x - d.frame.x) * d.scale,
            d.physical_origin.1 + (frame.y - d.frame.y) * d.scale,
        )
    } else {
        (frame.x, frame.y)
    };
    window.set_position(PhysicalPosition::new(px.round(), py.round()))?;
    if matches!(
        frame.mode,
        IslandWindowMode::Drag | IslandWindowMode::Flight
    ) {
        let _unlocked = window.set_ignore_cursor_events(false);
    }
    Ok(())
}

pub(super) fn set_pointer_grab(window: &WebviewWindow, grabbed: bool) -> tauri::Result<()> {
    let control = control_for(window);
    control
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .grabbed = grabbed;
    if grabbed {
        window.set_ignore_cursor_events(false)?;
    }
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
