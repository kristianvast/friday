use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::Path;

use serde_json::Value;

use crate::memory::error::Item;
use crate::memory::format::{
    clean_text, clean_title, day_string, now_seconds, render_markdown, take_chars,
};
use crate::memory::io::{resolve_safe_path, write_atomic};
use crate::memory::links::apply_links;
use crate::memory::store::StoreInner;

pub(super) fn apply_dream(
    inner: &mut StoreInner,
    reply: &Value,
    existing: &[Item],
    inbox: &[String],
) -> bool {
    let mut changed = false;
    let by_id: HashMap<&str, &Item> = existing.iter().map(|i| (i.id.as_str(), i)).collect();

    if let Some(updated) = reply.get("core").and_then(Value::as_str)
        && !updated.trim().is_empty()
        && inner.write_core(updated)
    {
        changed = true;
    }

    let today = day_string(now_seconds());
    let mut archived_lines = Vec::new();
    let mut archived = HashSet::new();

    if apply_archives(
        inner,
        reply,
        &by_id,
        &today,
        &mut archived_lines,
        &mut archived,
    ) {
        changed = true;
    }
    if apply_deletes(inner, reply, &by_id) {
        changed = true;
    }
    if apply_rewrites(inner, reply, &by_id) {
        changed = true;
    }
    if apply_promotions(
        inner,
        reply,
        &by_id,
        inbox,
        &today,
        &mut archived_lines,
        &mut archived,
    ) {
        changed = true;
    }
    if !archived_lines.is_empty() {
        append_archive(&inner.archive_file, &archived_lines);
    }

    inner.invalidate_cache();
    if apply_links(inner, reply) {
        changed = true;
    }
    inner.invalidate_cache();
    changed
}

fn apply_archives(
    inner: &StoreInner,
    reply: &Value,
    by_id: &HashMap<&str, &Item>,
    today: &str,
    archived_lines: &mut Vec<String>,
    archived: &mut HashSet<String>,
) -> bool {
    let mut changed = false;
    let Some(entries) = reply.get("archive").and_then(Value::as_array) else {
        return false;
    };
    for entry in entries {
        let Some(id) = entry.get("id").and_then(Value::as_str) else {
            continue;
        };
        let Some(&item) = by_id.get(id) else {
            continue;
        };
        let Some(path) = resolve_safe_path(&inner.root, id) else {
            continue;
        };
        if !path.exists() {
            continue;
        }
        let reason = clean_text(
            entry
                .get("reason")
                .and_then(Value::as_str)
                .unwrap_or("archived"),
        );
        archive_item(&path, today, item, &reason, archived_lines);
        archived.insert(id.to_owned());
        changed = true;
    }
    changed
}

fn apply_promotions(
    inner: &mut StoreInner,
    reply: &Value,
    by_id: &HashMap<&str, &Item>,
    inbox: &[String],
    today: &str,
    archived_lines: &mut Vec<String>,
    archived: &mut HashSet<String>,
) -> bool {
    let mut changed = false;
    let inbox_set: HashSet<&str> = inbox.iter().map(String::as_str).collect();
    let mut promoted = HashSet::new();
    if let Some(entries) = reply.get("promote").and_then(Value::as_array) {
        for entry in entries {
            let Some(id) = entry.get("id").and_then(Value::as_str) else {
                continue;
            };
            if !inbox_set.contains(id) || archived.contains(id) {
                continue;
            }
            let Some(&item) = by_id.get(id) else {
                continue;
            };
            let Some(path) = resolve_safe_path(&inner.root, id) else {
                continue;
            };
            if !path.exists() {
                continue;
            }
            let text = entry
                .get("text")
                .and_then(Value::as_str)
                .filter(|t| !clean_text(t).is_empty())
                .unwrap_or(&item.text);
            let kind = if item.kind == "saved" {
                item.kind.clone()
            } else {
                entry
                    .get("kind")
                    .and_then(Value::as_str)
                    .map_or_else(|| item.kind.clone(), str::to_lowercase)
            };
            let title = entry
                .get("title")
                .and_then(Value::as_str)
                .unwrap_or(&item.title);
            let _removed = fs::remove_file(&path);
            inner.invalidate_cache();
            changed = true;
            if inner
                .write_note(&kind, Some(title), text, now_seconds(), false)
                .is_some()
            {
                promoted.insert(id.to_owned());
            }
        }
    }
    for id in inbox {
        if promoted.contains(id) || archived.contains(id) {
            continue;
        }
        if let Some(&item) = by_id.get(id.as_str())
            && let Some(path) = resolve_safe_path(&inner.root, id)
        {
            archive_item(
                path.as_path(),
                today,
                item,
                "not kept from inbox",
                archived_lines,
            );
            archived.insert(id.clone());
            changed = true;
        }
    }
    changed
}

fn archive_item(
    path: &Path,
    today: &str,
    item: &Item,
    reason: &str,
    archived_lines: &mut Vec<String>,
) {
    let _removed = fs::remove_file(path);
    archived_lines.push(format!(
        "- {today} ({}): {} \u{2014} {} [{reason}]",
        item.id,
        item.title,
        take_chars(&item.text, 180)
    ));
}

fn append_archive(archive_file: &Path, archived_lines: &[String]) {
    let existing = fs::read_to_string(archive_file).unwrap_or_else(|_| "# Archive\n".to_owned());
    let sep = if existing.ends_with('\n') { "" } else { "\n" };
    let next = format!("{existing}{sep}{}\n", archived_lines.join("\n"));
    let _written = write_atomic(archive_file, &next);
}

fn apply_deletes(inner: &StoreInner, reply: &Value, by_id: &HashMap<&str, &Item>) -> bool {
    let mut changed = false;
    let removals: Vec<(&str, &str)> = reply
        .get("delete")
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|entry| {
                    let id = entry.get("id").and_then(Value::as_str)?;
                    let keeps = entry.get("duplicate_of").and_then(Value::as_str)?;
                    Some((id, keeps))
                })
                .collect()
        })
        .unwrap_or_default();
    let removed: HashSet<&str> = removals.iter().map(|(id, _)| *id).collect();
    for (id, keeps) in removals {
        if by_id.contains_key(id)
            && by_id.contains_key(keeps)
            && id != keeps
            && !removed.contains(keeps)
            && let Some(path) = resolve_safe_path(&inner.root, id)
            && fs::remove_file(&path).is_ok()
        {
            changed = true;
        }
    }
    changed
}

fn apply_rewrites(inner: &StoreInner, reply: &Value, by_id: &HashMap<&str, &Item>) -> bool {
    let mut changed = false;
    let Some(rewrites) = reply.get("rewrite").and_then(Value::as_array) else {
        return false;
    };
    for change in rewrites {
        let Some(id) = change.get("id").and_then(Value::as_str) else {
            continue;
        };
        let Some(&item) = by_id.get(id) else {
            continue;
        };
        let Some(text) = change.get("text").and_then(Value::as_str) else {
            continue;
        };
        let cleaned = clean_text(text);
        if cleaned.is_empty() {
            continue;
        }
        let Some(path) = resolve_safe_path(&inner.root, id) else {
            continue;
        };
        if !path.exists() {
            continue;
        }
        let title = change
            .get("title")
            .and_then(Value::as_str)
            .map(clean_title)
            .filter(|t| !t.is_empty())
            .unwrap_or_else(|| item.title.clone());
        let md = render_markdown(&item.kind, &title, now_seconds(), &cleaned, &item.links);
        if write_atomic(&path, &md).is_ok() {
            changed = true;
        }
    }
    changed
}
