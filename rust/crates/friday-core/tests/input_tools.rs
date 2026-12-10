#![expect(
    clippy::unwrap_used,
    reason = "assertion failures in test fixtures must stop the test"
)]

use std::sync::{Arc, Mutex};

use friday_core::chat::{ChatToolRegistry, DefaultChatTools};
use friday_core::home::FridayHome;
use friday_core::input_tools::{InputTools, ScreenTarget, map_screenshot_point, parse_scroll};
use friday_core::memory::Memory;
use friday_platform::{
    Action, BrowserTab, Button, CharRange, DesktopEnv, DisplayId, FieldText, GridPoint, Input,
    InstalledApp, Key, PlatformError, Rect, ScrollDirection, TextField, WindowInfo, WriteMode,
};
use serde_json::json;

#[derive(Default)]
struct FakeInput {
    actions: Mutex<Vec<(Action, DisplayId)>>,
    fail: Mutex<Option<&'static str>>,
}

impl Input for FakeInput {
    fn act(&self, action: &Action, display: DisplayId) -> Result<(), PlatformError> {
        if let Some(what) = *self.fail.lock().unwrap() {
            return Err(PlatformError::Denied { what });
        }
        self.actions.lock().unwrap().push((action.clone(), display));
        Ok(())
    }
}

struct FakeDesktop {
    focused: String,
    windows: Vec<WindowInfo>,
}

impl DesktopEnv for FakeDesktop {
    fn windows(&self) -> Result<Vec<WindowInfo>, PlatformError> {
        Ok(self.windows.clone())
    }
    fn focused_app(&self) -> Result<Option<String>, PlatformError> {
        Ok(Some(self.focused.clone()))
    }
    fn installed_apps(&self) -> Result<Vec<InstalledApp>, PlatformError> {
        Ok(Vec::new())
    }
    fn launch_app(&self, _app: &InstalledApp) -> Result<(), PlatformError> {
        Ok(())
    }
    fn open_url(&self, _url: &str) -> Result<(), PlatformError> {
        Ok(())
    }
    fn list_tabs(&self) -> Result<Vec<BrowserTab>, PlatformError> {
        Ok(Vec::new())
    }
    fn switch_tab(&self, _id: &str) -> Result<(), PlatformError> {
        Ok(())
    }
}

struct FakeField(Mutex<Option<FieldText>>);

impl TextField for FakeField {
    fn focused(&self) -> Result<Option<FieldText>, PlatformError> {
        Ok(self.0.lock().unwrap().clone())
    }
    fn write(&self, _text: &str, _mode: WriteMode) -> Result<(), PlatformError> {
        Ok(())
    }
}

fn target_display() -> ScreenTarget {
    ScreenTarget {
        display: DisplayId(2),
        number: 2,
        bounds: Rect {
            x: 1920.0,
            y: 100.0,
            width: 1440.0,
            height: 900.0,
        },
    }
}

fn fixture_tools() -> (Arc<FakeInput>, Arc<FakeField>, InputTools) {
    let fake_input = Arc::new(FakeInput::default());
    let desktop = Arc::new(FakeDesktop {
        focused: "Zed".to_owned(),
        windows: vec![WindowInfo {
            id: "w1".to_owned(),
            app: "Zed".to_owned(),
            title: "input_tools.rs".to_owned(),
            pid: 42,
            bounds: Some(Rect {
                x: 2000.0,
                y: 200.0,
                width: 800.0,
                height: 600.0,
            }),
            focused: true,
            minimized: false,
            hidden: false,
        }],
    });
    let field = Arc::new(FakeField(Mutex::new(Some(FieldText {
        app: "Zed".to_owned(),
        text: "hello mango".to_owned(),
        selection: CharRange { start: 11, len: 0 },
        bounds: None,
        secure: false,
        readable: true,
    }))));
    let tools = InputTools::new(
        Arc::clone(&fake_input) as Arc<dyn Input>,
        Some(desktop),
        Some(Arc::clone(&field) as Arc<dyn TextField>),
    );
    (fake_input, field, tools)
}

#[test]
fn maps_screenshot_coordinates_to_display_bounds_and_rejects_invalid() {
    let target = target_display();
    let (grid, (px, py)) = map_screenshot_point(500.0, 250.0, target).unwrap();
    assert_eq!(grid, GridPoint::new(500.0, 250.0).unwrap());
    assert!((px - 2640.0).abs() < 1e-6);
    assert!((py - 325.0).abs() < 1e-6);

    let (clamped, (cx, cy)) = map_screenshot_point(-50.0, 1400.0, target).unwrap();
    assert_eq!(clamped, GridPoint::new(0.0, 1000.0).unwrap());
    assert!((cx - 1920.0).abs() < 1e-6);
    assert!((cy - 1000.0).abs() < 1e-6);

    assert!(map_screenshot_point(f64::NAN, 10.0, target).is_err());
    assert!(map_screenshot_point(10.0, f64::INFINITY, target).is_err());
    let zero_target = ScreenTarget {
        bounds: Rect {
            x: 0.0,
            y: 0.0,
            width: 0.0,
            height: 900.0,
        },
        ..target
    };
    assert!(map_screenshot_point(500.0, 500.0, zero_target).is_err());
}

#[test]
fn parse_scroll_handles_pages_edges_horizontal_and_errors() {
    let bounds = target_display().bounds;
    assert_eq!(
        parse_scroll(1.0, "", false, bounds),
        Ok((ScrollDirection::Down, 7))
    );
    assert_eq!(
        parse_scroll(-0.5, "", false, bounds),
        Ok((ScrollDirection::Up, 4))
    );
    assert_eq!(
        parse_scroll(1.0, "", true, bounds),
        Ok((ScrollDirection::Right, 12))
    );
    assert_eq!(
        parse_scroll(-1.0, "", true, bounds),
        Ok((ScrollDirection::Left, 12))
    );
    assert_eq!(
        parse_scroll(0.0, "top", false, bounds),
        Ok((ScrollDirection::Up, 200))
    );
    assert_eq!(
        parse_scroll(0.0, "bottom", false, bounds),
        Ok((ScrollDirection::Down, 200))
    );
    assert_eq!(
        parse_scroll(0.0, "", false, bounds),
        Err("Pass pages or to".to_owned())
    );
    assert_eq!(
        parse_scroll(0.0, "middle", false, bounds),
        Err("to must be top or bottom".to_owned())
    );
}

#[test]
fn mouse_handlers_drive_fake_input_and_report_targets() {
    let (fake_input, _, tools) = fixture_tools();
    let target = Some(target_display());

    assert_eq!(
        tools
            .call("move_mouse", &json!({ "x": 500, "y": 500 }), target)
            .get("ok"),
        Some(&json!(true))
    );
    let click = tools.call(
        "click",
        &json!({ "x": 250, "y": 400, "right": true, "double": true }),
        target,
    );
    assert_eq!(click.get("clicked"), Some(&json!("Zed (input_tools.rs)")));
    assert_eq!(click.get("at_screen"), Some(&json!(2)));
    assert_eq!(click.get("front"), Some(&json!("Zed")));

    assert_eq!(
        tools
            .call(
                "drag",
                &json!({ "from_x": 100, "from_y": 200, "to_x": 800, "to_y": 600 }),
                target,
            )
            .get("ok"),
        Some(&json!(true))
    );
    let scroll = tools.call(
        "scroll",
        &json!({ "x": 250, "y": 400, "to": "bottom" }),
        target,
    );
    assert_eq!(
        scroll.get("scrolled_over"),
        Some(&json!("Zed (input_tools.rs)"))
    );
    assert_eq!(scroll.get("at_screen"), Some(&json!(2)));

    let recorded = fake_input.actions.lock().unwrap();
    assert_eq!(
        recorded.as_slice(),
        &[
            (
                Action::Move {
                    to: GridPoint::new(500.0, 500.0).unwrap()
                },
                DisplayId(2)
            ),
            (
                Action::Click {
                    at: GridPoint::new(250.0, 400.0).unwrap(),
                    button: Button::Right,
                    count: 2
                },
                DisplayId(2)
            ),
            (
                Action::Drag {
                    from: GridPoint::new(100.0, 200.0).unwrap(),
                    to: GridPoint::new(800.0, 600.0).unwrap()
                },
                DisplayId(2)
            ),
            (
                Action::Scroll {
                    at: GridPoint::new(250.0, 400.0).unwrap(),
                    direction: ScrollDirection::Down,
                    clicks: 200
                },
                DisplayId(2)
            ),
        ]
    );
}

#[test]
fn keyboard_handlers_and_error_paths_behave_explicitly() {
    let (fake_input, field, tools) = fixture_tools();
    let target = Some(target_display());

    let typed = tools.call("type_text", &json!({ "text": "mango" }), target);
    assert_eq!(typed.get("received_by"), Some(&json!("Zed")));
    assert_eq!(
        typed.get("typed_into"),
        Some(&json!("Zed field now ending \"hello mango\""))
    );

    field.0.lock().unwrap().as_mut().unwrap().secure = true;
    let secret = tools.call("type_text", &json!({ "text": "s3cr3t" }), target);
    assert!(
        !secret
            .get("typed_into")
            .unwrap()
            .as_str()
            .unwrap()
            .contains("hello mango")
    );

    let keys = tools.call("press_keys", &json!({ "keys": "ctrl+shift+p" }), target);
    assert_eq!(keys.get("received_by"), Some(&json!("Zed")));
    assert!(
        tools
            .call("press_keys", &json!({ "keys": "ctrl+notakey" }), target)
            .get("error")
            .is_some()
    );
    assert!(
        tools
            .call("click", &json!({ "x": 500, "y": 500 }), None)
            .get("error")
            .is_some()
    );

    *fake_input.fail.lock().unwrap() = Some("KDE fake input");
    let denied = tools.call("move_mouse", &json!({ "x": 10, "y": 10 }), target);
    assert!(
        denied
            .get("error")
            .and_then(|v| v.as_str())
            .is_some_and(|e| e.contains("KDE fake input"))
    );

    let recorded = fake_input.actions.lock().unwrap();
    assert_eq!(
        recorded.last(),
        Some(&(
            Action::Hotkey {
                keys: vec![Key::Control, Key::Shift, Key::Char('p')]
            },
            DisplayId(2)
        ))
    );
}

#[tokio::test]
async fn chat_tools_route_keyboard_when_wired_and_error_without_backend() {
    let dir = tempfile::tempdir().unwrap();
    let home = FridayHome::resolve_with(Some(&dir.path().to_string_lossy()), None).unwrap();
    let memory = Arc::new(Memory::new(dir.path()));

    let no_input = DefaultChatTools::new(home.clone(), Arc::clone(&memory), None, None);
    let err = no_input.run("type_text", json!({ "text": "hi" })).await;
    assert_eq!(err.get("status"), Some(&json!("error")));

    let fake_input = Arc::new(FakeInput::default());
    let tools = Arc::new(InputTools::new(
        Arc::clone(&fake_input) as Arc<dyn Input>,
        None,
        None,
    ));
    let wired = DefaultChatTools::new(home, memory, None, None).with_input(tools);
    let ok = wired.run("press_keys", json!({ "keys": "escape" })).await;
    assert_eq!(ok.get("status"), Some(&json!("ok")));
    assert_eq!(fake_input.actions.lock().unwrap().len(), 1);
}
