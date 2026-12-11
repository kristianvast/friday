use std::sync::{Mutex, PoisonError};

use friday_core::settings::Settings;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::island_heads::{DropEdge, DropPlacement, ScreenRect};

pub(crate) const PLACEMENT_KEY: &str = "friday.drop.placement.v1";
pub(crate) const MIN_FRACTION: f64 = 0.08;
pub(crate) const MAX_FRACTION: f64 = 0.92;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct MonitorInfo {
    pub(crate) id: String,
    pub(crate) frame: ScreenRect,
    pub(crate) work: ScreenRect,
    pub(crate) scale: f64,
    pub(crate) primary: bool,
    #[serde(skip)]
    pub(crate) physical_origin: (f64, f64),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub(crate) enum IslandWindowMode {
    Docked,
    Drag,
    Flight,
    Tuck,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct IslandWindowFrame {
    #[serde(rename = "screenID")]
    pub(crate) screen_id: String,
    #[cfg_attr(
        not(target_os = "linux"),
        expect(dead_code, reason = "used by Linux layer-shell anchoring")
    )]
    pub(crate) edge: Option<DropEdge>,
    pub(crate) x: f64,
    pub(crate) y: f64,
    pub(crate) width: f64,
    pub(crate) height: f64,
    pub(crate) mode: IslandWindowMode,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct IslandEnv {
    pub(crate) placement: DropPlacement,
    pub(crate) displays: Vec<MonitorInfo>,
    pub(crate) reduce_motion: bool,
    pub(crate) overlay_mode: &'static str,
}

#[derive(Debug, Default)]
pub(crate) struct IslandRuntimeState {
    inner: Mutex<RuntimeInner>,
}

#[derive(Debug)]
struct RuntimeInner {
    placement: DropPlacement,
    displays: Vec<MonitorInfo>,
}

impl Default for RuntimeInner {
    fn default() -> Self {
        Self {
            placement: default_placement("primary"),
            displays: Vec::new(),
        }
    }
}

impl IslandRuntimeState {
    pub(crate) fn new(placement: DropPlacement, displays: Vec<MonitorInfo>) -> Self {
        Self {
            inner: Mutex::new(RuntimeInner {
                placement,
                displays,
            }),
        }
    }

    pub(crate) fn placement(&self) -> DropPlacement {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .placement
            .clone()
    }

    pub(crate) fn set_placement(&self, placement: DropPlacement) {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .placement = placement;
    }

    pub(crate) fn displays(&self) -> Vec<MonitorInfo> {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .displays
            .clone()
    }

    pub(crate) fn set_displays(&self, displays: Vec<MonitorInfo>) {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .displays = displays;
    }

    pub(crate) fn current_display(&self) -> Option<MonitorInfo> {
        let guard = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        resolve_display(&guard.displays, &guard.placement.screen_id).cloned()
    }
}

pub(crate) fn default_placement(screen_id: &str) -> DropPlacement {
    DropPlacement {
        edge: DropEdge::Top,
        fraction: 0.5,
        screen_id: screen_id.to_owned(),
    }
}

pub(crate) fn resolve_display<'a>(
    displays: &'a [MonitorInfo],
    screen_id: &str,
) -> Option<&'a MonitorInfo> {
    displays
        .iter()
        .find(|d| d.id == screen_id)
        .or_else(|| displays.iter().find(|d| d.primary))
        .or_else(|| displays.first())
}

pub(crate) fn normalize_placement(
    raw_edge: &str,
    fraction: f64,
    screen_id: &str,
    displays: &[MonitorInfo],
) -> DropPlacement {
    let resolved_id =
        resolve_display(displays, screen_id).map_or_else(|| screen_id.to_owned(), |d| d.id.clone());
    let frac = if fraction.is_finite() {
        fraction.clamp(MIN_FRACTION, MAX_FRACTION)
    } else {
        0.5
    };
    match raw_edge {
        "left" => DropPlacement {
            edge: DropEdge::Left,
            fraction: frac,
            screen_id: resolved_id,
        },
        "right" => DropPlacement {
            edge: DropEdge::Right,
            fraction: frac,
            screen_id: resolved_id,
        },
        "top" => DropPlacement {
            edge: DropEdge::Top,
            fraction: frac,
            screen_id: resolved_id,
        },
        "notch" => DropPlacement {
            edge: DropEdge::Top,
            fraction: 0.5,
            screen_id: resolved_id,
        },
        "bottom" => DropPlacement {
            edge: if frac < 0.5 {
                DropEdge::Left
            } else {
                DropEdge::Right
            },
            fraction: MAX_FRACTION,
            screen_id: resolved_id,
        },
        _ => default_placement(&resolved_id),
    }
}

pub(crate) fn load_placement(settings: &Settings, displays: &[MonitorInfo]) -> DropPlacement {
    let fallback_id =
        resolve_display(displays, "").map_or_else(|| "primary".to_owned(), |d| d.id.clone());
    let Some(raw) = settings.raw_string(PLACEMENT_KEY) else {
        return default_placement(&fallback_id);
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return default_placement(&fallback_id);
    };
    let edge = val.get("edge").and_then(Value::as_str).unwrap_or("top");
    let fraction = val.get("fraction").and_then(Value::as_f64).unwrap_or(0.5);
    let screen_id = val
        .get("screenID")
        .or_else(|| val.get("screenId"))
        .and_then(Value::as_str)
        .unwrap_or(&fallback_id);
    normalize_placement(edge, fraction, screen_id, displays)
}

pub(crate) fn save_placement(settings: &Settings, placement: &DropPlacement) {
    let normalized = normalize_placement(
        match placement.edge {
            DropEdge::Left => "left",
            DropEdge::Right => "right",
            DropEdge::Top => "top",
        },
        placement.fraction,
        &placement.screen_id,
        &[],
    );
    if let Ok(encoded) = serde_json::to_string(&normalized) {
        let _saved = settings.set_value(PLACEMENT_KEY, Some(Value::String(encoded)));
    }
}

pub(crate) fn docked_startup_frame(
    placement: &DropPlacement,
    display: &MonitorInfo,
    width: f64,
    height: f64,
) -> IslandWindowFrame {
    let f = display.frame;
    let w = display.work;
    let frac = placement.fraction.clamp(MIN_FRACTION, MAX_FRACTION);
    let (x, y) = match placement.edge {
        DropEdge::Top => {
            let cx = w.x + frac * w.width;
            let clamped_x = (cx - width * 0.5).clamp(w.x, (w.max_x() - width).max(w.x));
            (clamped_x.round(), f.y.round())
        }
        DropEdge::Left => {
            let cy = w.y + frac * w.height;
            let clamped_y =
                (cy - height * 0.5).clamp(w.y + 4.0, (w.max_y() - height - 4.0).max(w.y + 4.0));
            (f.x.round(), clamped_y.round())
        }
        DropEdge::Right => {
            let cy = w.y + frac * w.height;
            let clamped_y =
                (cy - height * 0.5).clamp(w.y + 4.0, (w.max_y() - height - 4.0).max(w.y + 4.0));
            ((f.max_x() - width).round(), clamped_y.round())
        }
    };
    IslandWindowFrame {
        screen_id: display.id.clone(),
        edge: Some(placement.edge),
        x,
        y,
        width,
        height,
        mode: IslandWindowMode::Docked,
    }
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;

    use friday_core::home::FridayHome;

    use super::*;

    fn sample_displays() -> Vec<MonitorInfo> {
        vec![MonitorInfo {
            id: "disp-1".to_owned(),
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
        }]
    }

    #[test]
    fn normalize_maps_notch_and_bottom_and_clamps_fraction() {
        let displays = sample_displays();
        let notch = normalize_placement("notch", 0.2, "disp-1", &displays);
        assert_eq!(notch.edge, DropEdge::Top);
        assert!((notch.fraction - 0.5).abs() < 1e-9);

        let bot_left = normalize_placement("bottom", 0.3, "disp-1", &displays);
        assert_eq!(bot_left.edge, DropEdge::Left);
        assert!((bot_left.fraction - MAX_FRACTION).abs() < 1e-9);

        let bot_right = normalize_placement("bottom", 0.7, "disp-1", &displays);
        assert_eq!(bot_right.edge, DropEdge::Right);
        assert!((bot_right.fraction - MAX_FRACTION).abs() < 1e-9);

        let clamped = normalize_placement("left", 1.5, "unknown", &displays);
        assert_eq!(clamped.screen_id, "disp-1");
        assert!((clamped.fraction - MAX_FRACTION).abs() < 1e-9);
    }

    #[test]
    fn placement_round_trips_through_settings() -> Result<(), Box<dyn std::error::Error>> {
        let dir = std::env::temp_dir().join(format!("friday-placement-{}", std::process::id()));
        let _removed = std::fs::remove_dir_all(&dir);
        let home = FridayHome::resolve_with(None, Some(dir.clone()))?;
        let settings = Settings::load(&home, BTreeMap::new())?;
        let displays = sample_displays();

        let saved = DropPlacement {
            edge: DropEdge::Right,
            fraction: 0.37,
            screen_id: "disp-1".to_owned(),
        };
        save_placement(&settings, &saved);
        let loaded = load_placement(&settings, &displays);
        assert_eq!(loaded, saved);
        let _cleaned = std::fs::remove_dir_all(&dir);
        Ok(())
    }
}
