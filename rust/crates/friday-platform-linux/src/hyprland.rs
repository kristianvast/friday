use std::io::Cursor;
use std::process::{Command, Output};

use friday_platform::{
    CaptureOptions, Display, DisplayId, Frame, OwnWindows, PlatformError, Rect, Screen, WindowInfo,
};

use crate::capture_visibility;
use crate::frame;
use crate::output::Outputs;
use crate::screencopy;

mod input;
mod talk;

pub(super) use talk::listen;

pub(super) struct Hyprland;

impl Screen for Hyprland {
    fn displays(&self) -> Result<Vec<Display>, PlatformError> {
        Ok(Outputs::connect()?.displays())
    }

    fn capture_with(&self, options: CaptureOptions) -> Result<Frame, PlatformError> {
        let outputs = Outputs::connect()?;
        let display = match outputs.select(options.display) {
            Ok(output) => &output.display,
            Err(PlatformError::Unsupported { .. }) if options.display.is_none() => {
                let coords = cursor_position()?;
                &outputs.at(coords)?.display
            }
            Err(error) => return Err(error),
        };
        let _guard = HyprlandCaptureGuard::apply(options.own_windows);
        match screencopy::capture_output(display, options.cursor) {
            Ok(captured) => Ok(captured),
            Err(PlatformError::Unsupported { .. }) => capture_via_grim(display, options.cursor),
            Err(error) => Err(error),
        }
    }

    fn pointer_display(&self) -> Result<Option<DisplayId>, PlatformError> {
        let outputs = Outputs::connect()?;
        if let Ok(coords) = cursor_position()
            && let Ok(output) = outputs.at(coords)
        {
            return Ok(Some(output.display.id));
        }
        Ok(outputs.displays().first().map(|d| d.id))
    }

    fn pointer_position(&self) -> Result<Option<(f64, f64)>, PlatformError> {
        Ok(cursor_position().ok())
    }
}

fn capture_via_grim(display: &Display, cursor: bool) -> Result<Frame, PlatformError> {
    let mut command = timed("grim");
    command.args(["-o", &display.name, "-t", "png"]);
    if cursor {
        command.arg("-c");
    }
    let captured = run(command.arg("-"), frame::WHAT)?;
    frame::png(Cursor::new(captured.stdout), display)
}

fn cursor_position() -> Result<(f64, f64), PlatformError> {
    let position = run(timed("hyprctl").args(["-j", "cursorpos"]), frame::WHAT)?;
    let data: serde_json::Value = serde_json::from_slice(&position.stdout)
        .map_err(|error| PlatformError::failed(frame::WHAT, error))?;
    data.get("x")
        .and_then(serde_json::Value::as_f64)
        .zip(data.get("y").and_then(serde_json::Value::as_f64))
        .ok_or_else(|| crate::invalid(frame::WHAT, "Hyprland did not return pointer coordinates"))
}

struct HyprlandCaptureGuard {
    layers: Vec<String>,
    addresses: Vec<String>,
}

impl HyprlandCaptureGuard {
    fn apply(mode: OwnWindows) -> Self {
        let mut guard = Self {
            layers: Vec::new(),
            addresses: Vec::new(),
        };
        if mode == OwnWindows::Include {
            return guard;
        }
        for ns in capture_visibility::excluded_layers() {
            let rule = format!("no_screen_share on, match:namespace ^{ns}$");
            if run(
                timed("hyprctl").args(["keyword", "layerrule", &rule]),
                "hyprctl",
            )
            .is_ok()
            {
                guard.layers.push(ns);
            }
        }
        let own_pid = std::process::id();
        if let Ok(clients) = hyprland_windows() {
            for client in clients {
                if client.pid == own_pid && !capture_visibility::is_visible_window(&client.title) {
                    let target = format!("address:{}", client.id);
                    if run(
                        timed("hyprctl").args(["setprop", &target, "no_screen_share", "1"]),
                        "hyprctl",
                    )
                    .is_ok()
                    {
                        guard.addresses.push(client.id);
                    }
                }
            }
        }
        guard
    }
}

impl Drop for HyprlandCaptureGuard {
    fn drop(&mut self) {
        for ns in &self.layers {
            let rule = format!("no_screen_share off, match:namespace ^{ns}$");
            let _restored = run(
                timed("hyprctl").args(["keyword", "layerrule", &rule]),
                "hyprctl",
            );
        }
        for addr in &self.addresses {
            let target = format!("address:{addr}");
            let _restored = run(
                timed("hyprctl").args(["setprop", &target, "no_screen_share", "0"]),
                "hyprctl",
            );
        }
    }
}

pub(super) fn hyprland_windows() -> Result<Vec<WindowInfo>, PlatformError> {
    let clients_out = run(timed("hyprctl").args(["-j", "clients"]), "Hyprland windows")?;
    let clients: Vec<serde_json::Value> = serde_json::from_slice(&clients_out.stdout)
        .map_err(|error| PlatformError::failed("Hyprland windows", error))?;
    let active_addr = run(
        timed("hyprctl").args(["-j", "activewindow"]),
        "Hyprland active window",
    )
    .ok()
    .and_then(|out| serde_json::from_slice::<serde_json::Value>(&out.stdout).ok())
    .and_then(|val| {
        val.get("address")
            .and_then(serde_json::Value::as_str)
            .map(str::to_owned)
    });

    let mut out = Vec::with_capacity(clients.len());
    for client in clients {
        let id = client
            .get("address")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("")
            .to_owned();
        let app = client
            .get("class")
            .and_then(serde_json::Value::as_str)
            .filter(|s| !s.is_empty())
            .or_else(|| {
                client
                    .get("initialClass")
                    .and_then(serde_json::Value::as_str)
            })
            .unwrap_or("unknown")
            .to_owned();
        let title = client
            .get("title")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("")
            .to_owned();
        let pid = client
            .get("pid")
            .and_then(serde_json::Value::as_u64)
            .and_then(|p| u32::try_from(p).ok())
            .unwrap_or(0);
        let at = client.get("at").and_then(serde_json::Value::as_array);
        let size = client.get("size").and_then(serde_json::Value::as_array);
        let bounds = match (at, size) {
            (Some(pos), Some(dim)) if pos.len() >= 2 && dim.len() >= 2 => {
                let x = pos.first().and_then(serde_json::Value::as_f64);
                let y = pos.get(1).and_then(serde_json::Value::as_f64);
                let width = dim.first().and_then(serde_json::Value::as_f64);
                let height = dim.get(1).and_then(serde_json::Value::as_f64);
                match (x, y, width, height) {
                    (Some(x), Some(y), Some(width), Some(height))
                        if width > 0.0 && height > 0.0 =>
                    {
                        Some(Rect {
                            x,
                            y,
                            width,
                            height,
                        })
                    }
                    _ => None,
                }
            }
            _ => None,
        };
        let hidden = client
            .get("hidden")
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(false);
        let mapped = client
            .get("mapped")
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(true);
        let focused = active_addr.as_deref() == Some(id.as_str());
        out.push(WindowInfo {
            id,
            app,
            title,
            pid,
            bounds,
            focused,
            minimized: !mapped,
            hidden,
        });
    }
    Ok(out)
}

pub(super) fn hyprland_cursor_position() -> Option<(f64, f64)> {
    cursor_position().ok()
}

pub(super) fn hyprland_fullscreen_displays() -> Vec<String> {
    let Ok(active_out) = run(
        timed("hyprctl").args(["-j", "activewindow"]),
        "Hyprland fullscreen check",
    ) else {
        return Vec::new();
    };
    let Ok(active) = serde_json::from_slice::<serde_json::Value>(&active_out.stdout) else {
        return Vec::new();
    };
    let is_fullscreen = match active.get("fullscreen") {
        Some(serde_json::Value::Bool(b)) => *b,
        Some(serde_json::Value::Number(n)) => n.as_u64().is_some_and(|v| v >= 2),
        _ => false,
    };
    if !is_fullscreen {
        return Vec::new();
    }
    let Some(mon_id) = active.get("monitor").and_then(serde_json::Value::as_i64) else {
        return Vec::new();
    };
    let Ok(monitors_out) = run(
        timed("hyprctl").args(["-j", "monitors"]),
        "Hyprland monitors",
    ) else {
        return Vec::new();
    };
    let Ok(monitors) = serde_json::from_slice::<Vec<serde_json::Value>>(&monitors_out.stdout)
    else {
        return Vec::new();
    };
    monitors
        .into_iter()
        .find(|m| m.get("id").and_then(serde_json::Value::as_i64) == Some(mon_id))
        .and_then(|m| {
            m.get("name")
                .and_then(serde_json::Value::as_str)
                .map(str::to_owned)
        })
        .into_iter()
        .collect()
}

pub(super) fn focus_window_by_title(title: &str) {
    let escaped = title.replace(',', " ");
    let arg = format!("title:{escaped}");
    let _focused = run(
        timed("hyprctl").args(["dispatch", "focuswindow", &arg]),
        "Hyprland focus window",
    );
}

pub(super) fn timed(program: &str) -> Command {
    let mut command = Command::new("timeout");
    command.args(["--kill-after=1", "8", program]);
    command
}

pub(super) fn run(command: &mut Command, what: &'static str) -> Result<Output, PlatformError> {
    let output = command
        .output()
        .map_err(|error| PlatformError::failed(what, error))?;
    if output.status.success() {
        return Ok(output);
    }
    let detail = String::from_utf8_lossy(&output.stderr);
    if output.status.code() == Some(127) || detail.contains("does not support") {
        return Err(PlatformError::unsupported(what, detail.trim()));
    }
    Err(PlatformError::failed(
        what,
        std::io::Error::other(format!("{}: {}", output.status, detail.trim())),
    ))
}
