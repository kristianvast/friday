mod coords;
mod pointer_halo;

use std::fmt;
use std::sync::{Arc, Mutex, PoisonError};

use friday_platform::{Action, Button, DesktopEnv, DisplayId, Input, TextField};
use serde_json::{Value, json};

use crate::keyboard::parse_key_chord;

pub use coords::{ScreenTarget, map_screenshot_point, parse_scroll};
use coords::{find_window_at, format_focused_field, format_window_label};
use pointer_halo::PointerHalo;
pub use pointer_halo::PointerSample;

pub const DIRECT_INPUT_TOOLS: &[&str] = &[
    "move_mouse",
    "click",
    "drag",
    "scroll",
    "type_text",
    "press_keys",
];

pub fn is_direct_input_tool(name: &str) -> bool {
    DIRECT_INPUT_TOOLS.contains(&name)
}

pub struct InputTools {
    input: Arc<dyn Input>,
    desktop: Option<Arc<dyn DesktopEnv>>,
    field: Option<Arc<dyn TextField>>,
    fallback_target: Mutex<Option<ScreenTarget>>,
    halo: Option<PointerHalo>,
}

impl fmt::Debug for InputTools {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("InputTools").finish_non_exhaustive()
    }
}

impl InputTools {
    pub fn new(
        input: Arc<dyn Input>,
        desktop: Option<Arc<dyn DesktopEnv>>,
        field: Option<Arc<dyn TextField>>,
    ) -> Self {
        Self {
            input,
            desktop,
            field,
            fallback_target: Mutex::new(None),
            halo: None,
        }
    }

    #[must_use]
    pub fn with_pointer_halo(
        mut self,
        screen: Arc<dyn friday_platform::Screen>,
        sample: impl Fn(PointerSample) + Send + Sync + 'static,
    ) -> Self {
        self.halo = Some(PointerHalo::new(screen, sample));
        self
    }

    fn pointer_action(
        &self,
        action: &Action,
        target: ScreenTarget,
    ) -> Result<(), friday_platform::PlatformError> {
        if let Some(halo) = &self.halo {
            halo.act(self.input.as_ref(), action, target)
        } else {
            self.input.act(action, target.display)
        }
    }

    pub fn set_fallback_target(&self, target: ScreenTarget) {
        let mut slot = self
            .fallback_target
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        *slot = Some(target);
    }

    pub fn call(&self, name: &str, args: &Value, latest: Option<ScreenTarget>) -> Value {
        let target = latest.or_else(|| {
            *self
                .fallback_target
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
        });
        let mut result = match name {
            "move_mouse" => self.move_mouse(args, target),
            "click" => self.click(args, target),
            "drag" => self.drag(args, target),
            "scroll" => self.scroll(args, target),
            "type_text" => self.type_text(args, target),
            "press_keys" => self.press_keys(args, target),
            other => json!({ "error": format!("Unknown input tool {other}") }),
        };
        if let Value::Object(ref mut map) = result
            && !map.contains_key("error")
        {
            map.insert("front".to_owned(), Value::String(self.front_app()));
        }
        result
    }

    fn move_mouse(&self, args: &Value, target: Option<ScreenTarget>) -> Value {
        let Some(target) = target else {
            return no_screen_target();
        };
        let (Some(x), Some(y)) = (coord_arg(args, "x"), coord_arg(args, "y")) else {
            return json!({ "error": "Pass numeric x and y coordinates (0-1000)." });
        };
        let (to, _) = match map_screenshot_point(x, y, target) {
            Ok(mapped) => mapped,
            Err(err) => return json!({ "error": err }),
        };
        match self.pointer_action(&Action::Move { to }, target) {
            Ok(()) => json!({ "ok": true }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    fn click(&self, args: &Value, target: Option<ScreenTarget>) -> Value {
        let Some(target) = target else {
            return no_screen_target();
        };
        let (Some(x), Some(y)) = (coord_arg(args, "x"), coord_arg(args, "y")) else {
            return json!({ "error": "Pass numeric x and y coordinates (0-1000)." });
        };
        let (at, pixel) = match map_screenshot_point(x, y, target) {
            Ok(mapped) => mapped,
            Err(err) => return json!({ "error": err }),
        };
        let button = if bool_arg(args, "right") {
            Button::Right
        } else {
            Button::Left
        };
        let count = if bool_arg(args, "double") { 2 } else { 1 };
        let clicked = self.describe_at(pixel);
        match self.pointer_action(&Action::Click { at, button, count }, target) {
            Ok(()) => json!({ "ok": true, "clicked": clicked, "at_screen": target.number }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    fn drag(&self, args: &Value, target: Option<ScreenTarget>) -> Value {
        let Some(target) = target else {
            return no_screen_target();
        };
        let (Some(fx), Some(fy), Some(tx), Some(ty)) = (
            coord_arg(args, "from_x"),
            coord_arg(args, "from_y"),
            coord_arg(args, "to_x"),
            coord_arg(args, "to_y"),
        ) else {
            return json!({
                "error": "Pass numeric from_x, from_y, to_x, to_y coordinates (0-1000)."
            });
        };
        let (from, _) = match map_screenshot_point(fx, fy, target) {
            Ok(mapped) => mapped,
            Err(err) => return json!({ "error": err }),
        };
        let (to, _) = match map_screenshot_point(tx, ty, target) {
            Ok(mapped) => mapped,
            Err(err) => return json!({ "error": err }),
        };
        match self.pointer_action(&Action::Drag { from, to }, target) {
            Ok(()) => json!({ "ok": true }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    fn scroll(&self, args: &Value, target: Option<ScreenTarget>) -> Value {
        let Some(target) = target else {
            return no_screen_target();
        };
        let (Some(x), Some(y)) = (coord_arg(args, "x"), coord_arg(args, "y")) else {
            return json!({ "error": "Pass numeric x and y coordinates (0-1000)." });
        };
        let (at, pixel) = match map_screenshot_point(x, y, target) {
            Ok(mapped) => mapped,
            Err(err) => return json!({ "error": err }),
        };
        let pages = args.get("pages").and_then(Value::as_f64).unwrap_or(0.0);
        let to = args.get("to").and_then(Value::as_str).unwrap_or("");
        let (direction, clicks) =
            match parse_scroll(pages, to, bool_arg(args, "horizontal"), target.bounds) {
                Ok(parsed) => parsed,
                Err(err) => return json!({ "error": err }),
            };
        let action = Action::Scroll {
            at,
            direction,
            clicks,
        };
        match self.pointer_action(&action, target) {
            Ok(()) => json!({
                "ok": true,
                "at_screen": target.number,
                "scrolled_over": self.describe_at(pixel),
            }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    fn type_text(&self, args: &Value, target: Option<ScreenTarget>) -> Value {
        let text = args.get("text").and_then(Value::as_str).unwrap_or("");
        if text.is_empty() {
            return json!({ "error": "Provide text to type." });
        }
        let display = target.map_or(DisplayId(0), |t| t.display);
        let action = Action::Type {
            text: text.to_owned(),
        };
        match self.input.act(&action, display) {
            Ok(()) => json!({
                "ok": true,
                "received_by": self.front_app(),
                "typed_into": self.describe_focused_field(),
            }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    fn press_keys(&self, args: &Value, target: Option<ScreenTarget>) -> Value {
        let raw = args.get("keys").and_then(Value::as_str).unwrap_or("");
        let keys = match parse_key_chord(raw) {
            Ok(keys) => keys,
            Err(err) => return json!({ "error": err.to_string() }),
        };
        let display = target.map_or(DisplayId(0), |t| t.display);
        match self.input.act(&Action::Hotkey { keys }, display) {
            Ok(()) => json!({ "ok": true, "received_by": self.front_app() }),
            Err(err) => json!({ "error": err.to_string() }),
        }
    }

    fn front_app(&self) -> String {
        self.desktop
            .as_ref()
            .and_then(|d| d.focused_app().ok().flatten())
            .filter(|name| !name.trim().is_empty())
            .unwrap_or_else(|| "unknown".to_owned())
    }

    fn describe_at(&self, (px, py): (f64, f64)) -> String {
        let Some(desktop) = &self.desktop else {
            return "unknown".to_owned();
        };
        if let Ok(windows) = desktop.windows()
            && let Some(win) = find_window_at(&windows, px, py)
        {
            return format_window_label(win);
        }
        self.front_app()
    }

    fn describe_focused_field(&self) -> String {
        let Some(field) = &self.field else {
            return "focused field does not report its text: look at the screen".to_owned();
        };
        match field.focused() {
            Ok(info) => format_focused_field(info.as_ref()),
            Err(_) => "focused field does not report its text: look at the screen".to_owned(),
        }
    }
}

fn no_screen_target() -> Value {
    json!({ "error": "No screenshot frame is available to map coordinates." })
}

fn coord_arg(args: &Value, key: &str) -> Option<f64> {
    args.get(key)
        .and_then(Value::as_f64)
        .filter(|v| v.is_finite())
}

fn bool_arg(args: &Value, key: &str) -> bool {
    args.get(key).and_then(Value::as_bool).unwrap_or(false)
}
