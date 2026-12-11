use std::collections::HashMap;
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_core::log::Log;
use gtk::cairo::{RectangleInt, Region};
use gtk::gdk::prelude::MonitorExt;
use gtk::prelude::WidgetExt;
use gtk_layer_shell::{Edge, KeyboardMode, Layer, LayerShell};
use serde::Serialize;
use tauri::{Emitter, LogicalSize, Manager, WebviewWindow};

use super::HitRect;
use crate::app_state::AppStateStore;
use crate::bridge;
use crate::island_heads::{DropEdge, ScreenRect};
use crate::island_placement::{
    IslandRuntimeState, IslandWindowFrame, IslandWindowMode, MonitorInfo, resolve_display,
};

const POINTER_SCREEN_INTERVAL: Duration = Duration::from_millis(400);
const FULLSCREEN_INTERVAL: Duration = Duration::from_millis(800);

pub(super) const OVERLAY_MODE: &str = "monitor";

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

#[derive(Default)]
struct SizeCache(Mutex<HashMap<String, (i32, i32)>>);

pub(super) fn reduce_motion() -> bool {
    false
}

pub(super) fn list_displays(window: &WebviewWindow) -> Vec<MonitorInfo> {
    let wayland_names: Vec<(ScreenRect, String)> = friday_platform_linux::Desktop::detect()
        .ok()
        .and_then(|d| d.screen().displays().ok())
        .map(|list| {
            list.into_iter()
                .map(|d| {
                    (
                        ScreenRect {
                            x: d.bounds.x,
                            y: d.bounds.y,
                            width: d.bounds.width,
                            height: d.bounds.height,
                        },
                        d.name,
                    )
                })
                .collect()
        })
        .unwrap_or_default();

    let Ok(gtk_win) = window.gtk_window() else {
        return Vec::new();
    };
    let gdk = gtk_win.display();
    let count = gdk.n_monitors();
    let mut out = Vec::with_capacity(usize::try_from(count.max(0)).unwrap_or(0));
    for i in 0..count {
        let Some(mon) = gdk.monitor(i) else {
            continue;
        };
        let g = mon.geometry();
        let w = mon.workarea();
        let frame = ScreenRect {
            x: f64::from(g.x()),
            y: f64::from(g.y()),
            width: f64::from(g.width()),
            height: f64::from(g.height()),
        };
        let work = ScreenRect {
            x: f64::from(w.x()),
            y: f64::from(w.y()),
            width: f64::from(w.width()),
            height: f64::from(w.height()),
        };
        let matched_name = wayland_names
            .iter()
            .find(|(b, _)| {
                (b.x - frame.x).abs() < 2.0
                    && (b.y - frame.y).abs() < 2.0
                    && (b.width - frame.width).abs() < 2.0
                    && (b.height - frame.height).abs() < 2.0
            })
            .map(|(_, name)| name.clone());
        let id = matched_name
            .or_else(|| mon.model().map(|s| s.to_string()).filter(|s| !s.is_empty()))
            .unwrap_or_else(|| format!("monitor-{i}"));
        out.push(MonitorInfo {
            id,
            frame,
            work,
            scale: f64::from(mon.scale_factor().max(1)),
            primary: mon.is_primary() || i == 0,
            physical_origin: (frame.x, frame.y),
        });
    }
    out
}

pub(super) fn place(
    window: &WebviewWindow,
    initial: Option<&IslandWindowFrame>,
) -> tauri::Result<()> {
    let gtk_window = window.gtk_window()?;
    if gtk_layer_shell::is_supported() {
        gtk_window.init_layer_shell();
        gtk_window.set_layer(Layer::Overlay);
        gtk_window.set_namespace("friday-island");
        gtk_window.set_keyboard_mode(KeyboardMode::None);
        gtk_window.set_exclusive_zone(-1);
        let displays = list_displays(window);
        if let Some(frame) = initial {
            apply_layer_shell_sync(window, frame, &displays);
        } else {
            gtk_window.set_anchor(Edge::Top, true);
        }
    }
    gtk_window.input_shape_combine_region(Some(&Region::create()));

    if window.label() == super::LABEL {
        let watched = window.clone();
        std::thread::spawn(move || {
            linux_watch_loop(&watched);
        });
    }
    Ok(())
}

fn linux_watch_loop(watched: &WebviewWindow) {
    let Ok(desktop) = friday_platform_linux::Desktop::detect() else {
        return;
    };
    let mut last_pointer = Instant::now();
    let mut last_fullscreen = Instant::now();
    let mut prev_screen = String::new();
    let mut prev_fullscreen: Vec<String> = Vec::new();
    loop {
        std::thread::sleep(Duration::from_millis(200));
        if watched.get_webview_window(watched.label()).is_none() {
            return;
        }
        if last_pointer.elapsed() >= POINTER_SCREEN_INTERVAL {
            last_pointer = Instant::now();
            if let Some(runtime) = watched.try_state::<IslandRuntimeState>() {
                let displays = runtime.displays();
                if displays.len() > 1
                    && let Some((px, py)) = desktop.pointer_position()
                    && let Some(hit) = displays.iter().find(|d| d.frame.contains(px, py))
                    && hit.id != prev_screen
                {
                    prev_screen.clone_from(&hit.id);
                    let _sent = watched.emit_to(
                        watched.label(),
                        "island-pointer-screen",
                        PointerScreenEvent {
                            x: px,
                            y: py,
                            screen_id: hit.id.clone(),
                        },
                    );
                }
            }
        }
        if last_fullscreen.elapsed() >= FULLSCREEN_INTERVAL {
            last_fullscreen = Instant::now();
            let current = desktop.fullscreen_display_names();
            if current != prev_fullscreen {
                prev_fullscreen.clone_from(&current);
                if let Some(runtime) = watched.try_state::<IslandRuntimeState>() {
                    let on_island = current.contains(&runtime.placement().screen_id);
                    if let Some(store) = watched.try_state::<AppStateStore>() {
                        let next = store.update(|s| s.full_screen_video = on_island);
                        bridge::emit_state(watched.app_handle(), &next);
                    }
                }
                let _sent = watched.emit_to(
                    watched.label(),
                    "island-fullscreen",
                    FullscreenEvent {
                        screen_ids: current,
                    },
                );
            }
        }
    }
}

pub(super) fn apply_frame(
    window: &WebviewWindow,
    frame: IslandWindowFrame,
    displays: Vec<MonitorInfo>,
) -> tauri::Result<()> {
    let target = window.clone();
    window.run_on_main_thread(move || {
        apply_layer_shell_sync(&target, &frame, &displays);
    })
}

fn apply_layer_shell_sync(
    window: &WebviewWindow,
    frame: &IslandWindowFrame,
    displays: &[MonitorInfo],
) {
    let Ok(gtk_win) = window.gtk_window() else {
        return;
    };
    if !gtk_layer_shell::is_supported() {
        return;
    }
    let display = resolve_display(displays, &frame.screen_id);
    if let Some(d) = display {
        let gdk = gtk_win.display();
        for i in 0..gdk.n_monitors() {
            if let Some(mon) = gdk.monitor(i) {
                let g = mon.geometry();
                if (f64::from(g.x()) - d.frame.x).abs() < 2.0
                    && (f64::from(g.y()) - d.frame.y).abs() < 2.0
                {
                    if gtk_win.monitor().as_ref() != Some(&mon) {
                        gtk_win.set_monitor(&mon);
                    }
                    break;
                }
            }
        }
    }

    let (mon_x, mon_y, mon_w, mon_h) = display.map_or((0.0, 0.0, 1440.0, 900.0), |d| {
        (d.frame.x, d.frame.y, d.frame.width, d.frame.height)
    });

    gtk_win.set_exclusive_zone(-1);
    let (target_w, target_h) = match frame.mode {
        IslandWindowMode::Drag | IslandWindowMode::Flight => {
            gtk_win.set_anchor(Edge::Top, true);
            gtk_win.set_anchor(Edge::Left, true);
            gtk_win.set_anchor(Edge::Right, false);
            gtk_win.set_anchor(Edge::Bottom, false);
            gtk_win.set_layer_shell_margin(Edge::Top, 0);
            gtk_win.set_layer_shell_margin(Edge::Left, 0);
            gtk_win.set_layer_shell_margin(Edge::Right, 0);
            gtk_win.set_layer_shell_margin(Edge::Bottom, 0);
            if frame.mode == IslandWindowMode::Drag {
                gtk_win.input_shape_combine_region(None);
            }
            (mon_w, mon_h)
        }
        IslandWindowMode::Docked | IslandWindowMode::Tuck => {
            #[expect(
                clippy::cast_possible_truncation,
                reason = "logical screen margins fit in i32"
            )]
            match frame.edge {
                Some(DropEdge::Left) => {
                    gtk_win.set_anchor(Edge::Left, true);
                    gtk_win.set_anchor(Edge::Top, true);
                    gtk_win.set_anchor(Edge::Right, false);
                    gtk_win.set_anchor(Edge::Bottom, false);
                    gtk_win.set_layer_shell_margin(Edge::Left, 0);
                    gtk_win.set_layer_shell_margin(Edge::Right, 0);
                    gtk_win.set_layer_shell_margin(Edge::Top, (frame.y - mon_y).round() as i32);
                }
                Some(DropEdge::Right) => {
                    gtk_win.set_anchor(Edge::Right, true);
                    gtk_win.set_anchor(Edge::Top, true);
                    gtk_win.set_anchor(Edge::Left, false);
                    gtk_win.set_anchor(Edge::Bottom, false);
                    gtk_win.set_layer_shell_margin(Edge::Right, 0);
                    gtk_win.set_layer_shell_margin(Edge::Left, 0);
                    gtk_win.set_layer_shell_margin(Edge::Top, (frame.y - mon_y).round() as i32);
                }
                Some(DropEdge::Top) | None => {
                    gtk_win.set_anchor(Edge::Top, true);
                    gtk_win.set_anchor(Edge::Left, true);
                    gtk_win.set_anchor(Edge::Right, false);
                    gtk_win.set_anchor(Edge::Bottom, false);
                    gtk_win.set_layer_shell_margin(Edge::Top, 0);
                    gtk_win.set_layer_shell_margin(Edge::Right, 0);
                    gtk_win.set_layer_shell_margin(Edge::Left, (frame.x - mon_x).round() as i32);
                }
            }
            (frame.width.max(16.0), frame.height.max(16.0))
        }
    };

    if window.try_state::<SizeCache>().is_none() {
        window.app_handle().manage(SizeCache::default());
    }
    #[expect(
        clippy::cast_possible_truncation,
        reason = "window dimensions are small positive logical sizes"
    )]
    let key = (target_w.round() as i32, target_h.round() as i32);
    let cache = window.state::<SizeCache>();
    let changed = {
        let mut map = cache.0.lock().unwrap_or_else(PoisonError::into_inner);
        let prev = map.insert(window.label().to_owned(), key);
        prev != Some(key)
    };
    if changed && let Err(err) = window.set_size(LogicalSize::new(target_w, target_h)) {
        Log::write(&format!("island: set_size failed: {err}"));
    }
}

pub(super) fn set_pointer_grab(window: &WebviewWindow, grabbed: bool) -> tauri::Result<()> {
    let target = window.clone();
    window.run_on_main_thread(move || {
        if let Ok(gtk_win) = target.gtk_window()
            && grabbed
        {
            gtk_win.input_shape_combine_region(None);
        }
    })
}

pub(super) fn set_interactive(window: &WebviewWindow, rects: Vec<HitRect>) -> tauri::Result<()> {
    let target = window.clone();
    window.run_on_main_thread(move || match target.gtk_window() {
        Ok(gtk_window) => {
            let rects: Vec<RectangleInt> = rects
                .iter()
                .map(|rect| RectangleInt::new(rect.x, rect.y, rect.width, rect.height))
                .collect();
            gtk_window.input_shape_combine_region(Some(&Region::create_rectangles(&rects)));
        }
        Err(error) => eprintln!("island: {error}"),
    })
}

pub(super) fn set_keyboard_focus(window: &WebviewWindow, focus: bool) -> tauri::Result<()> {
    let target = window.clone();
    let mode = if focus {
        KeyboardMode::OnDemand
    } else {
        KeyboardMode::None
    };
    window.run_on_main_thread(move || match target.gtk_window() {
        Ok(gtk_window) => {
            if gtk_layer_shell::is_supported() {
                gtk_window.set_keyboard_mode(mode);
            }
        }
        Err(error) => eprintln!("island: {error}"),
    })
}
