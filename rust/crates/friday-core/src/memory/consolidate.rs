use std::collections::HashSet;
use std::fs;

use serde_json::Value;

use crate::memory::error::Item;
use crate::memory::format::{clean_text, clean_title, now_seconds, render_markdown};
use crate::memory::io::{read_item, resolve_safe_path, write_atomic};
use crate::memory::store::StoreInner;

pub(super) fn apply_consolidation(
    inner: &mut StoreInner,
    reply: &Value,
    existing: &[Item],
) -> bool {
    let mut changed = false;
    if let Some(summary) = reply.get("summary").and_then(Value::as_str)
        && !summary.trim().is_empty()
    {
        inner.append_session(summary, now_seconds());
        changed = true;
    }

    let known: HashSet<&str> = existing.iter().map(|i| i.id.as_str()).collect();
    let removals: Vec<(&str, &str)> = reply
        .get("delete")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|entry| {
                    let id = entry.get("id").and_then(Value::as_str)?;
                    let keeps = entry
                        .get("duplicate_of")
                        .and_then(Value::as_str)
                        .unwrap_or("");
                    Some((id, keeps))
                })
                .collect()
        })
        .unwrap_or_default();
    let removed: HashSet<&str> = removals.iter().map(|(id, _)| *id).collect();
    for (id, keeps) in removals {
        let valid = known.contains(id)
            && (keeps.is_empty()
                || (known.contains(keeps) && id != keeps && !removed.contains(keeps)));
        if valid
            && let Some(path) = resolve_safe_path(&inner.root, id)
            && fs::remove_file(&path).is_ok()
        {
            changed = true;
        }
    }

    if let Some(rewrites) = reply.get("rewrite").and_then(Value::as_array) {
        for change in rewrites {
            let Some(id) = change.get("id").and_then(Value::as_str) else {
                continue;
            };
            let Some(text) = change.get("text").and_then(Value::as_str) else {
                continue;
            };
            if !known.contains(id) {
                continue;
            }
            let cleaned = clean_text(text);
            if cleaned.is_empty() {
                continue;
            }
            let Some(path) = resolve_safe_path(&inner.root, id) else {
                continue;
            };
            let Some(item) = read_item(&path, id) else {
                continue;
            };
            let title = change
                .get("title")
                .and_then(Value::as_str)
                .map(clean_title)
                .filter(|t| !t.is_empty())
                .unwrap_or(item.title);
            let md = render_markdown(&item.kind, &title, now_seconds(), &cleaned, &item.links);
            if write_atomic(&path, &md).is_ok() {
                changed = true;
            }
        }
    }

    if changed {
        inner.invalidate_cache();
    }
    changed
}
