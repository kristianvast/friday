use std::fs;
use std::path::{Component, Path, PathBuf};
use std::time::UNIX_EPOCH;

use crate::memory::error::Item;
use crate::memory::format::{is_valid_kind, parse_frontmatter, parse_timestamp};

pub fn read_item(path: &Path, rel_path: &str) -> Option<Item> {
    let raw = fs::read_to_string(path).ok()?;
    let (meta, body) = parse_frontmatter(&raw);
    let cleaned_body = body.trim();
    if cleaned_body.is_empty() {
        return None;
    }
    let fallback_kind = if rel_path.starts_with("people/") {
        "person"
    } else {
        "fact"
    };
    let kind = meta
        .get("kind")
        .map(|k| k.to_lowercase())
        .filter(|k| is_valid_kind(k))
        .unwrap_or_else(|| fallback_kind.to_owned());
    let fallback_title = path
        .file_stem()
        .and_then(|s| s.to_str())
        .map_or_else(String::new, title_case_stem);
    let title = meta
        .get("title")
        .filter(|t| !t.is_empty())
        .cloned()
        .unwrap_or(fallback_title);
    let mtime = fs::metadata(path)
        .ok()
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map_or(0.0, |d| d.as_secs_f64());
    let updated = meta
        .get("updated")
        .and_then(|v| parse_timestamp(v))
        .unwrap_or(mtime);
    let links = meta
        .get("links")
        .map(|v| {
            v.split(',')
                .map(|s| s.trim().to_owned())
                .filter(|s| !s.is_empty())
                .collect()
        })
        .unwrap_or_default();
    Some(Item {
        id: rel_path.to_owned(),
        kind,
        title,
        text: cleaned_body.to_owned(),
        updated,
        links,
    })
}

fn title_case_stem(stem: &str) -> String {
    stem.replace('-', " ")
        .split(' ')
        .map(|word| {
            let mut chars = word.chars();
            match chars.next() {
                None => String::new(),
                Some(first) => {
                    let mut out = first.to_uppercase().to_string();
                    out.push_str(&chars.as_str().to_lowercase());
                    out
                }
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn resolve_safe_path(root: &Path, rel_path: &str) -> Option<PathBuf> {
    if rel_path.is_empty()
        || rel_path.contains("..")
        || rel_path.starts_with('/')
        || rel_path.starts_with('\\')
    {
        return None;
    }
    let mut path = root.to_path_buf();
    for component in Path::new(rel_path).components() {
        match component {
            Component::Normal(part) => path.push(part),
            Component::CurDir => {}
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => return None,
        }
    }
    if path == root {
        return None;
    }
    Some(path)
}

pub fn write_atomic(path: &Path, content: &str) -> Result<(), std::io::Error> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut tmp = path.as_os_str().to_os_string();
    tmp.push(".tmp");
    let tmp_path = PathBuf::from(tmp);
    fs::write(&tmp_path, content)?;
    // AUDIT F5: memory holds conversation state and canary tokens; owner-only before rename.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600))?;
    }
    fs::rename(&tmp_path, path)
}
