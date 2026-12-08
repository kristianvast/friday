use std::fs;
use std::path::PathBuf;

use serde_json::{Value, json};

use crate::connections::rfc3986_encode;
use crate::log::Log;

use super::desk_locate::{expand_tilde, installed_location};
use super::runner::Subagents;

pub const FINDER_SELECTION_UNAVAILABLE: &str = "Attaching the file manager's selection is not available on this system yet. Ask which files to attach and pass their paths in files.";

pub fn normalize_and_validate_paths(paths: &[String]) -> Result<Vec<String>, String> {
    let mut attached = Vec::new();
    for raw in paths {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let expanded = expand_tilde(trimmed);
        let path_str = expanded.to_string_lossy().into_owned();
        let meta = fs::metadata(&expanded).map_err(|_| format!("No file at {path_str}."))?;
        if meta.is_dir() {
            return Err(format!(
                "{path_str} is a folder; attach files, not folders."
            ));
        }
        attached.push(path_str);
    }
    Ok(attached)
}

pub fn append_attached_files(goal: &str, attached: &[String]) -> String {
    if attached.is_empty() {
        return goal.to_owned();
    }
    let mut out = String::from(goal);
    for path in attached {
        out.push_str("\n[Attached file: ");
        out.push_str(path);
        out.push(']');
    }
    out
}

pub fn build_draft_url(goal: &str, folder: &str, agent: &str, attachments: &[String]) -> String {
    let provider = if agent.is_empty() { "omo" } else { agent };
    let mut url = format!(
        "https://app.t3.codes/new?prompt={}&project={}&provider={}",
        rfc3986_encode(goal),
        rfc3986_encode(folder),
        rfc3986_encode(provider),
    );
    for path in attachments {
        url.push_str("&attach=");
        url.push_str(&rfc3986_encode(path));
    }
    url
}

impl Subagents {
    pub(super) async fn stage_screenshot(&self, id: &str) -> Option<String> {
        let capturer = self.lock().screenshot.clone();
        let Some(capturer) = capturer else {
            Log::write("subagents: screenshot for hand-off failed: screen capture unavailable");
            return None;
        };
        let bytes = match capturer.capture_jpeg().await {
            Ok(bytes) if !bytes.is_empty() => bytes,
            Ok(_) => {
                Log::write("subagents: screenshot for hand-off failed: empty capture");
                return None;
            }
            Err(err) => {
                Log::write(&format!("subagents: screenshot for hand-off failed: {err}"));
                return None;
            }
        };
        let dir = self
            .file
            .parent()
            .map_or_else(std::env::temp_dir, |p| p.join("handoff-attachments"));
        if let Err(err) = fs::create_dir_all(&dir) {
            Log::write(&format!("subagents: screenshot for hand-off failed: {err}"));
            return None;
        }
        let ext = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
            "png"
        } else {
            "jpg"
        };
        let path: PathBuf = dir.join(format!("friday-handoff-{id}.{ext}"));
        if let Err(err) = fs::write(&path, &bytes) {
            Log::write(&format!("subagents: screenshot for hand-off failed: {err}"));
            return None;
        }
        Some(path.to_string_lossy().into_owned())
    }

    pub(super) async fn with_optional_screenshot(
        &self,
        id: &str,
        screenshot: bool,
        attached: Vec<String>,
    ) -> Vec<String> {
        let mut all = Vec::with_capacity(attached.len() + usize::from(screenshot));
        if screenshot && let Some(shot) = self.stage_screenshot(id).await {
            all.push(shot);
        }
        all.extend(attached);
        all
    }

    pub(super) fn open_draft(
        &self,
        goal: &str,
        folder: &str,
        agent: &str,
        attachments: &[String],
    ) -> Value {
        let desk = if let Some(override_desk) = self.lock().desk_override.clone() {
            override_desk
        } else {
            if installed_location().is_none() {
                return json!({ "error": "Friday Chat is not installed." });
            }
            let Some(desk) = self.configured_desk() else {
                return json!({ "error": "Friday Chat is not installed." });
            };
            desk
        };
        let url = build_draft_url(goal, folder, agent, attachments);
        if !desk.launch_app(&[url]) {
            return json!({
                "error": "Could not open the draft: failed to start Friday Chat."
            });
        }
        json!({
            "drafted": true,
            "message": "The draft is open in Friday Chat for the user to read and send. Nothing runs until they send it."
        })
    }
}
