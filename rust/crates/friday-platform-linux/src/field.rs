use std::collections::VecDeque;
use std::time::{Duration, Instant};

use friday_platform::{CharRange, FieldText, PlatformError, TextField, WriteMode};
use zbus::blocking::{Connection, Proxy, connection::Builder};
use zbus::zvariant::OwnedObjectPath;

use crate::invalid;

const WHAT: &str = "AT-SPI text field";
const ACCESSIBLE: &str = "org.a11y.atspi.Accessible";
const TEXT: &str = "org.a11y.atspi.Text";
const EDITABLE_TEXT: &str = "org.a11y.atspi.EditableText";
const EDITABLE: u32 = 1 << 7;
const FOCUSED: u32 = 1 << 12;
const PASSWORD_TEXT: u32 = 40;
const ROOT: &str = "/org/a11y/atspi/accessible/root";
type Object = (String, OwnedObjectPath);

pub(super) struct Field;

struct Focused {
    object: Object,
    app: Object,
    secure: bool,
}

impl TextField for Field {
    fn focused(&self) -> Result<Option<FieldText>, PlatformError> {
        let bus = accessibility_bus()?;
        let Some(focused) = find_focused(&bus)? else {
            return Ok(None);
        };
        let app = proxy(&bus, &focused.app, ACCESSIBLE)?
            .get_property("Name")
            .map_err(bus_error)?;
        let (text, selection) = if focused.secure {
            (String::new(), CharRange { start: 0, len: 0 })
        } else {
            let proxy = proxy(&bus, &focused.object, TEXT)?;
            let text = proxy.call("GetText", &(0i32, -1i32)).map_err(bus_error)?;
            let selection = selection(&proxy)?;
            (
                text,
                CharRange {
                    start: usize::try_from(selection.0)
                        .map_err(|error| PlatformError::failed(WHAT, error))?,
                    len: usize::try_from(selection.1 - selection.0)
                        .map_err(|error| PlatformError::failed(WHAT, error))?,
                },
            )
        };
        Ok(Some(FieldText {
            app,
            text,
            selection,
            bounds: None,
            secure: focused.secure,
            readable: true,
        }))
    }

    fn write(&self, value: &str, mode: WriteMode) -> Result<(), PlatformError> {
        let bus = accessibility_bus()?;
        let focused =
            find_focused(&bus)?.ok_or_else(|| invalid(WHAT, "no focused editable field"))?;
        if focused.secure {
            return Err(PlatformError::Denied { what: WHAT });
        }
        let edit = proxy(&bus, &focused.object, EDITABLE_TEXT)?;
        let changed: bool = match mode {
            WriteMode::ReplaceAll => edit.call("SetTextContents", &(value,)).map_err(bus_error)?,
            WriteMode::Insert | WriteMode::Retype(_) => {
                let text = proxy(&bus, &focused.object, TEXT)?;
                let (mut start, end) = selection(&text)?;
                if let WriteMode::Retype(erase) = mode {
                    let erase =
                        i32::try_from(erase).map_err(|error| PlatformError::failed(WHAT, error))?;
                    start = start.saturating_sub(erase).max(0);
                }
                if start != end {
                    let deleted: bool =
                        edit.call("DeleteText", &(start, end)).map_err(bus_error)?;
                    if !deleted {
                        return Err(PlatformError::Denied { what: WHAT });
                    }
                }
                let bytes = i32::try_from(value.len())
                    .map_err(|error| PlatformError::failed(WHAT, error))?;
                edit.call("InsertText", &(start, value, bytes))
                    .map_err(bus_error)?
            }
        };
        if changed {
            Ok(())
        } else {
            Err(PlatformError::Denied { what: WHAT })
        }
    }
}

fn accessibility_bus() -> Result<Connection, PlatformError> {
    let timeout = Duration::from_secs(2);
    let session = Builder::session()
        .map_err(bus_error)?
        .method_timeout(timeout)
        .build()
        .map_err(bus_error)?;
    let address: String = Proxy::new(&session, "org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus")
        .map_err(bus_error)?
        .call("GetAddress", &())
        .map_err(bus_error)?;
    Builder::address(address.as_str())
        .map_err(bus_error)?
        .method_timeout(timeout)
        .build()
        .map_err(bus_error)
}

fn find_focused(bus: &Connection) -> Result<Option<Focused>, PlatformError> {
    let root = Proxy::new(bus, "org.a11y.atspi.Registry", ROOT, ACCESSIBLE).map_err(bus_error)?;
    let apps: Vec<Object> = root.call("GetChildren", &()).map_err(bus_error)?;
    let mut visit: VecDeque<_> = apps.iter().cloned().enumerate().collect();
    let deadline = Instant::now() + Duration::from_secs(3);
    while let Some((app_index, object)) = visit.pop_front() {
        if Instant::now() >= deadline {
            return Err(invalid(WHAT, "accessibility traversal timed out"));
        }
        let node = proxy(bus, &object, ACCESSIBLE)?;
        let states: Vec<u32> = match node.call("GetState", &()) {
            Ok(states) => states,
            Err(error) if vanished(&error) => continue,
            Err(error) => return Err(bus_error(error)),
        };
        if states.first().is_some_and(|state| state & FOCUSED != 0) {
            let role: u32 = node.call("GetRole", &()).map_err(bus_error)?;
            let secure = role == PASSWORD_TEXT;
            if secure || states.first().is_some_and(|state| state & EDITABLE != 0) {
                let app = apps
                    .get(app_index)
                    .ok_or_else(|| invalid(WHAT, "missing accessible application"))?
                    .clone();
                drop(node);
                return Ok(Some(Focused {
                    object,
                    app,
                    secure,
                }));
            }
        }
        let children: Vec<Object> = match node.call("GetChildren", &()) {
            Ok(children) => children,
            Err(error) if vanished(&error) => continue,
            Err(error) => return Err(bus_error(error)),
        };
        visit.extend(
            children
                .into_iter()
                .filter(|(_, path)| path.as_str() != "/org/a11y/atspi/null")
                .map(|child| (app_index, child)),
        );
    }
    Ok(None)
}

fn selection(text: &Proxy<'_>) -> Result<(i32, i32), PlatformError> {
    let selections: i32 = text.call("GetNSelections", &()).map_err(bus_error)?;
    let (start, end): (i32, i32) = if selections > 0 {
        text.call("GetSelection", &(0i32,)).map_err(bus_error)?
    } else {
        let caret = text.get_property("CaretOffset").map_err(bus_error)?;
        (caret, caret)
    };
    if start < 0 || end < 0 {
        return Err(invalid(WHAT, "invalid AT-SPI text offset"));
    }
    Ok((start.min(end), start.max(end)))
}

fn proxy<'a>(
    bus: &Connection,
    object: &'a Object,
    interface: &'static str,
) -> Result<Proxy<'a>, PlatformError> {
    Proxy::new(bus, object.0.as_str(), object.1.as_str(), interface).map_err(bus_error)
}

fn vanished(error: &zbus::Error) -> bool {
    matches!(error, zbus::Error::MethodError(name, _, _) if matches!(name.as_str(),
        "org.freedesktop.DBus.Error.UnknownObject" | "org.freedesktop.DBus.Error.ServiceUnknown"
        | "org.freedesktop.DBus.Error.NameHasNoOwner"))
}

fn bus_error(error: zbus::Error) -> PlatformError {
    match error {
        zbus::Error::MethodError(ref name, _, _)
            if name.as_str() == "org.freedesktop.DBus.Error.AccessDenied" =>
        {
            PlatformError::Denied { what: WHAT }
        }
        zbus::Error::MethodError(ref name, _, _)
            if matches!(
                name.as_str(),
                "org.freedesktop.DBus.Error.UnknownMethod"
                    | "org.freedesktop.DBus.Error.ServiceUnknown"
            ) =>
        {
            PlatformError::unsupported(WHAT, name.as_str())
        }
        error => PlatformError::failed(WHAT, error),
    }
}
