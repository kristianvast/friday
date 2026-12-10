use friday_platform::CharRange;
use serde_json::{Value, json};

use crate::mask::mask_secrets;

use super::deliver::{deliver_text, snapshot_focused};
use super::ports::{WriterFuture, WriterToolHandler};
use super::service::WriterService;
use super::text_ops::slice_chars;
use super::types::{NO_FIELD_MESSAGE, WriterError};

impl WriterService {
    pub fn read_field(&self) -> Value {
        let Ok(target) = snapshot_focused(&*self.deps.field) else {
            return json!({ "error": NO_FIELD_MESSAGE });
        };
        if target.paste {
            return json!({
                "app": target.app,
                "note": "This field's text can't be read; look at the screen instead. write_text still inserts at the cursor."
            });
        }
        let selected = slice_chars(&target.text, target.selection).unwrap_or("");
        json!({
            "app": target.app,
            "text": mask_secrets(&target.text),
            "selected": mask_secrets(selected),
        })
    }

    pub fn write_text(&self, text: &str, replace_all: bool) -> Value {
        if self.is_busy() {
            return json!({ "error": WriterError::Busy.to_string() });
        }
        if text.is_empty() {
            return json!({ "error": WriterError::EmptyText.to_string() });
        }
        let Ok(target) = snapshot_focused(&*self.deps.field) else {
            return json!({ "error": NO_FIELD_MESSAGE });
        };
        let range = if replace_all {
            CharRange {
                start: 0,
                len: target.text.chars().count(),
            }
        } else {
            target.selection
        };
        match deliver_text(&*self.deps.field, &target, range, text, 0) {
            Ok(()) => {
                let mut result = json!({
                    "app": target.app,
                    "written": text.chars().count(),
                });
                if replace_all
                    && target.paste
                    && let Value::Object(ref mut map) = result
                {
                    map.insert(
                        "note".to_owned(),
                        Value::String("The field could not be read, so the text was inserted at the cursor instead of replacing it.".to_owned()),
                    );
                }
                result
            }
            Err(err) => json!({ "error": err.to_string() }),
        }
    }
}

impl WriterToolHandler for WriterService {
    fn call<'a>(&'a self, name: &'a str, args: &'a Value) -> WriterFuture<'a, Value> {
        Box::pin(async move {
            match name {
                "read_field" => self.read_field(),
                "write_text" => {
                    let text = args.get("text").and_then(Value::as_str).unwrap_or("");
                    let whole = args
                        .get("replace_all")
                        .and_then(Value::as_bool)
                        .unwrap_or(false);
                    self.write_text(text, whole)
                }
                other => json!({ "error": format!("Unknown writer tool {other}") }),
            }
        })
    }
}
