use friday_platform::{CharRange, FieldText, TextField, WriteMode};

use super::text_ops::apply_replacement;
use super::types::{WriterError, WriterTarget};

pub fn snapshot_focused(field: &dyn TextField) -> Result<WriterTarget, WriterError> {
    let focused = field
        .focused()
        .map_err(|err| WriterError::Delivery(err.to_string()))?
        .ok_or(WriterError::NoField)?;
    if focused.secure {
        return Err(WriterError::PasswordField);
    }
    Ok(target_from_field(focused))
}

pub fn target_from_field(field: FieldText) -> WriterTarget {
    let total_chars = field.text.chars().count();
    let start = field.selection.start.min(total_chars);
    let len = field.selection.len.min(total_chars.saturating_sub(start));
    WriterTarget {
        app: field.app,
        text: field.text,
        selection: CharRange { start, len },
        bounds: field.bounds,
        paste: !field.readable,
        secure: field.secure,
    }
}

pub fn deliver_text(
    field: &dyn TextField,
    target: &WriterTarget,
    range: CharRange,
    text: &str,
    erase: usize,
) -> Result<(), WriterError> {
    let write = |text: &str, mode| {
        field
            .write(text, mode)
            .map_err(|err| WriterError::Delivery(err.to_string()))
    };
    if target.paste {
        return write(text, WriteMode::Retype(erase));
    }
    let expected = apply_replacement(&target.text, range, text);
    if expected == target.text {
        return Ok(());
    }
    if range.start == 0 && range.len == target.text.chars().count() {
        write(text, WriteMode::ReplaceAll)
    } else if range == target.selection {
        write(text, WriteMode::Insert)
    } else {
        write(&expected, WriteMode::ReplaceAll)
    }
}
