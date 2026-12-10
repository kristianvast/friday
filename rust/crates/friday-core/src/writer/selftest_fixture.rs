use std::sync::{Arc, Mutex, PoisonError};

use friday_platform::{CharRange, FieldText, PlatformError, Rect, TextField, WriteMode};

use super::deliver::snapshot_focused;
use super::text_ops::apply_replacement;
use super::types::WriterTarget;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum FixtureSlot {
    View,
    Field,
    Secure,
}

#[derive(Debug)]
struct MemoryFieldState {
    focused: FixtureSlot,
    view: String,
    view_sel: CharRange,
    field: String,
    secure: String,
}

#[derive(Debug)]
pub struct MemoryTextField {
    inner: Mutex<MemoryFieldState>,
}

impl Default for MemoryTextField {
    fn default() -> Self {
        Self {
            inner: Mutex::new(MemoryFieldState {
                focused: FixtureSlot::View,
                view: String::new(),
                view_sel: CharRange { start: 0, len: 0 },
                field: String::new(),
                secure: String::new(),
            }),
        }
    }
}

impl MemoryTextField {
    pub fn set_view(&self, text: &str, selection: CharRange) {
        let mut g = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        g.focused = FixtureSlot::View;
        text.clone_into(&mut g.view);
        g.view_sel = selection;
    }

    pub fn focus_secondary(&self) {
        let mut g = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        g.focused = FixtureSlot::Field;
    }

    pub fn focus_secure(&self, secret: &str) {
        let mut g = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        g.focused = FixtureSlot::Secure;
        secret.clone_into(&mut g.secure);
    }

    pub fn view_text(&self) -> String {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .view
            .clone()
    }

    pub fn field_text(&self) -> String {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .field
            .clone()
    }

    pub fn secure_text(&self) -> String {
        self.inner
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .secure
            .clone()
    }
}

impl TextField for MemoryTextField {
    fn focused(&self) -> Result<Option<FieldText>, PlatformError> {
        let g = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        let field = match g.focused {
            FixtureSlot::View => FieldText {
                app: "Friday writer selftest".to_owned(),
                text: g.view.clone(),
                selection: g.view_sel,
                bounds: Some(Rect {
                    x: 120.0,
                    y: 220.0,
                    width: 380.0,
                    height: 120.0,
                }),
                secure: false,
                readable: true,
            },
            FixtureSlot::Field => FieldText {
                app: "Friday writer selftest".to_owned(),
                text: g.field.clone(),
                selection: CharRange {
                    start: g.field.chars().count(),
                    len: 0,
                },
                bounds: Some(Rect {
                    x: 120.0,
                    y: 360.0,
                    width: 380.0,
                    height: 28.0,
                }),
                secure: false,
                readable: true,
            },
            FixtureSlot::Secure => FieldText {
                app: "Friday writer selftest".to_owned(),
                text: String::new(),
                selection: CharRange { start: 0, len: 0 },
                bounds: Some(Rect {
                    x: 120.0,
                    y: 400.0,
                    width: 380.0,
                    height: 28.0,
                }),
                secure: true,
                readable: true,
            },
        };
        Ok(Some(field))
    }

    fn write(&self, text: &str, mode: WriteMode) -> Result<(), PlatformError> {
        let mut g = self.inner.lock().unwrap_or_else(PoisonError::into_inner);
        match g.focused {
            FixtureSlot::Secure => Err(PlatformError::Denied {
                what: "write secure field",
            }),
            FixtureSlot::Field => {
                match mode {
                    WriteMode::ReplaceAll => text.clone_into(&mut g.field),
                    WriteMode::Insert | WriteMode::Retype(_) => g.field.push_str(text),
                }
                Ok(())
            }
            FixtureSlot::View => {
                match mode {
                    WriteMode::ReplaceAll => {
                        text.clone_into(&mut g.view);
                        g.view_sel = CharRange {
                            start: g.view.chars().count(),
                            len: 0,
                        };
                    }
                    WriteMode::Insert | WriteMode::Retype(_) => {
                        let sel = g.view_sel;
                        g.view = apply_replacement(&g.view, sel, text);
                        g.view_sel = CharRange {
                            start: sel.start + text.chars().count(),
                            len: 0,
                        };
                    }
                }
                Ok(())
            }
        }
    }
}

pub trait WriterFixtureHarness: Send + Sync {
    fn text_field(&self) -> Arc<dyn TextField>;
    fn set_view(&self, text: &str, selection: CharRange) -> Option<WriterTarget>;
    fn focus_secondary(&self);
    fn focus_secure(&self, secret: &str);
    fn view_text(&self) -> String;
    fn field_text(&self) -> String;
    fn secure_text(&self) -> String;
}

#[derive(Debug, Default)]
pub struct MemoryFixtureHarness(pub Arc<MemoryTextField>);

impl WriterFixtureHarness for MemoryFixtureHarness {
    fn text_field(&self) -> Arc<dyn TextField> {
        Arc::clone(&self.0) as Arc<dyn TextField>
    }

    fn set_view(&self, text: &str, selection: CharRange) -> Option<WriterTarget> {
        self.0.set_view(text, selection);
        snapshot_focused(self.0.as_ref()).ok()
    }

    fn focus_secondary(&self) {
        self.0.focus_secondary();
    }

    fn focus_secure(&self, secret: &str) {
        self.0.focus_secure(secret);
    }

    fn view_text(&self) -> String {
        self.0.view_text()
    }

    fn field_text(&self) -> String {
        self.0.field_text()
    }

    fn secure_text(&self) -> String {
        self.0.secure_text()
    }
}
