use std::sync::{Mutex, PoisonError};

use friday_core::log::Log;
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Listener, Manager, WebviewWindow};

use crate::island_heads::ScreenRect;
use crate::island_placement::{MonitorInfo, resolve_display};
use crate::writer_overlay::{configure_floating, ensure_window};

pub(crate) const LABEL: &str = "hoop";
const PANEL_WIDTH: f64 = 124.0;
const PANEL_HEIGHT: f64 = 236.0;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct HoopWireState {
    pub(crate) visible: bool,
    pub(crate) edge: String,
    pub(crate) panel: ScreenRect,
    pub(crate) board: ScreenRect,
    pub(crate) face: f64,
    pub(crate) back: f64,
    pub(crate) front: f64,
    pub(crate) rim: f64,
    pub(crate) streak: u32,
    pub(crate) swish_tick: u32,
    pub(crate) miss_tick: u32,
    pub(crate) reduce_motion: bool,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(tag = "action", rename_all = "camelCase")]
pub(crate) enum HoopCommand {
    Show {
        #[serde(rename = "screenID")]
        screen_id: String,
        state: HoopWireState,
    },
    Update {
        state: HoopWireState,
    },
    Hide {
        animated: bool,
        state: HoopWireState,
    },
}

#[derive(Default)]
struct HoopHost {
    ready: bool,
    latest: Option<HoopWireState>,
}

pub(crate) fn init(app: &AppHandle) {
    app.manage(Mutex::new(HoopHost::default()));
    let handle = app.clone();
    app.listen("hoop-ready", move |_| {
        let app = handle.clone();
        let _scheduled = handle.run_on_main_thread(move || {
            let state = app.state::<Mutex<HoopHost>>();
            let mut host = state.lock().unwrap_or_else(PoisonError::into_inner);
            host.ready = true;
            if let Some(wire) = host.latest.clone() {
                let _sent = app.emit_to(LABEL, "hoop-state", wire);
            }
        });
    });
}

pub(crate) fn handle_command(app: &AppHandle, cmd: HoopCommand, displays: &[MonitorInfo]) {
    let handle = app.clone();
    let owned_displays = displays.to_vec();
    let _scheduled = app.run_on_main_thread(move || {
        if let Err(err) = apply_command(&handle, cmd, &owned_displays) {
            Log::write(&format!("island hoop: {err}"));
        }
    });
}

fn apply_command(app: &AppHandle, cmd: HoopCommand, displays: &[MonitorInfo]) -> tauri::Result<()> {
    match cmd {
        HoopCommand::Show { screen_id, state } => {
            let win = ensure_window(
                app,
                LABEL,
                "index.html?view=hoop",
                PANEL_WIDTH,
                PANEL_HEIGHT,
            )?;
            position_hoop(&win, &screen_id, state.panel, displays);
            store_and_emit(app, state);
            if !win.is_visible().unwrap_or(false) {
                let _shown = win.show();
            }
        }
        HoopCommand::Update { state } => {
            store_and_emit(app, state);
        }
        HoopCommand::Hide { animated, state } => {
            store_and_emit(app, state);
            if let Some(win) = app.get_webview_window(LABEL) {
                if animated {
                    let handle = app.clone();
                    tauri::async_runtime::spawn(async move {
                        tokio::time::sleep(std::time::Duration::from_millis(380)).await;
                        let app = handle.clone();
                        let _scheduled = handle.run_on_main_thread(move || {
                            let host = app.state::<Mutex<HoopHost>>();
                            let visible = host
                                .lock()
                                .unwrap_or_else(PoisonError::into_inner)
                                .latest
                                .as_ref()
                                .is_some_and(|s| s.visible);
                            if !visible && let Some(w) = app.get_webview_window(LABEL) {
                                let _hidden = w.hide();
                            }
                        });
                    });
                } else {
                    let _hidden = win.hide();
                }
            }
        }
    }
    Ok(())
}

fn store_and_emit(app: &AppHandle, wire: HoopWireState) {
    let state = app.state::<Mutex<HoopHost>>();
    let mut host = state.lock().unwrap_or_else(PoisonError::into_inner);
    host.latest = Some(wire.clone());
    if host.ready {
        let _sent = app.emit_to(LABEL, "hoop-state", wire);
    }
}

fn position_hoop(
    win: &WebviewWindow,
    screen_id: &str,
    panel: ScreenRect,
    displays: &[MonitorInfo],
) {
    let display = resolve_display(displays, screen_id);
    #[cfg(target_os = "linux")]
    {
        use gtk::gdk::prelude::MonitorExt;
        use gtk::prelude::WidgetExt;
        use gtk_layer_shell::{Edge, LayerShell};
        let mut local_x = panel.x;
        let mut local_y = panel.y;
        if let Ok(gtk_win) = win.gtk_window()
            && gtk_layer_shell::is_supported()
        {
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
                local_x = panel.x - d.frame.x;
                local_y = panel.y - d.frame.y;
            }
            gtk_win.set_exclusive_zone(-1);
            gtk_win.set_anchor(Edge::Top, true);
            gtk_win.set_anchor(Edge::Left, true);
            gtk_win.set_anchor(Edge::Right, false);
            gtk_win.set_anchor(Edge::Bottom, false);
            #[expect(
                clippy::cast_possible_truncation,
                reason = "hoop coordinates fit in i32 layer-shell margins"
            )]
            {
                gtk_win.set_layer_shell_margin(Edge::Left, local_x.round() as i32);
                gtk_win.set_layer_shell_margin(Edge::Top, local_y.round() as i32);
            }
        }
        configure_floating(
            win,
            local_x,
            local_y,
            panel.width,
            panel.height,
            false,
            false,
        );
    }
    #[cfg(not(target_os = "linux"))]
    {
        let (phys_x, phys_y) = if let Some(d) = display {
            (
                d.physical_origin.0 + (panel.x - d.frame.x) * d.scale,
                d.physical_origin.1 + (panel.y - d.frame.y) * d.scale,
            )
        } else {
            (panel.x, panel.y)
        };
        configure_floating(win, phys_x, phys_y, panel.width, panel.height, false, false);
    }
}
