pub mod catalog;

use std::collections::BTreeSet;
use std::fs;
use std::path::PathBuf;

use friday_setup::prompts::{FridayContext, LanguageConfig, friday as friday_prompt};

use crate::home::FridayHome;
use crate::memory::current_platform;

pub use catalog::{CATALOG, SkillDef};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SkillAvailability {
    Ready,
    NeedsSetup,
    Unavailable,
}

#[derive(Debug, Clone)]
pub struct SkillsStore {
    file: PathBuf,
    enabled: Vec<String>,
}

impl SkillsStore {
    pub fn open(home: &FridayHome) -> Self {
        let file = home.join("skills.json");
        let enabled = read_saved(&file);
        Self { file, enabled }
    }

    pub fn reload(&mut self) {
        self.enabled = read_saved(&self.file);
    }

    pub fn enabled_ids(&self) -> &[String] {
        &self.enabled
    }

    pub fn set_enabled(&mut self, ids: &[&str]) -> bool {
        self.enabled = normalize(ids.iter().copied());
        if let Some(parent) = self.file.parent()
            && fs::create_dir_all(parent).is_err()
        {
            return false;
        }
        serde_json::to_vec_pretty(&self.enabled)
            .is_ok_and(|bytes| fs::write(&self.file, bytes).is_ok())
    }

    pub fn unavailable_ids() -> BTreeSet<&'static str> {
        CATALOG
            .iter()
            .filter(|skill| skill.snippet.is_none())
            .map(|skill| skill.id)
            .collect()
    }

    pub fn availability(id: &str) -> SkillAvailability {
        let Some(skill) = CATALOG.iter().find(|s| s.id == id) else {
            return SkillAvailability::Unavailable;
        };
        if skill.snippet.is_none() {
            return SkillAvailability::Unavailable;
        }
        match skill.required_bin {
            Some(bin) if find_executable(bin).is_none() => SkillAvailability::NeedsSetup,
            _ => SkillAvailability::Ready,
        }
    }

    pub fn instruction_block(&self, chat: bool) -> String {
        let lines: Vec<String> = self
            .enabled
            .iter()
            .filter_map(|id| {
                let skill = CATALOG.iter().find(|s| s.id == id)?;
                let snippet = skill.snippet?;
                if skill.chat_only && !chat {
                    return None;
                }
                Some(format!("- {}: {snippet}", skill.display_name))
            })
            .collect();
        if lines.is_empty() {
            String::new()
        } else {
            format!("Enabled skills:\n{}", lines.join("\n"))
        }
    }
}

fn read_saved(file: &PathBuf) -> Vec<String> {
    let Ok(bytes) = fs::read(file) else {
        return Vec::new();
    };
    let Ok(saved) = serde_json::from_slice::<Vec<String>>(&bytes) else {
        return Vec::new();
    };
    normalize(saved.iter().map(String::as_str))
}

fn normalize<'a>(ids: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let mut seen = BTreeSet::new();
    let mut out = Vec::new();
    for id in ids {
        let is_built_in = CATALOG.iter().any(|s| s.id == id && s.snippet.is_some());
        if is_built_in && seen.insert(id) {
            out.push(id.to_owned());
        }
    }
    out
}

fn find_executable(name: &str) -> Option<PathBuf> {
    let paths = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&paths) {
        let candidate = dir.join(name);
        if candidate.is_file() {
            return Some(candidate);
        }
        #[cfg(windows)]
        {
            let exe = dir.join(format!("{name}.exe"));
            if exe.is_file() {
                return Some(exe);
            }
        }
    }
    None
}

pub fn selftest(home: &FridayHome) -> bool {
    let mut expected_unavailable: BTreeSet<&str> = BTreeSet::from([
        "google-workspace",
        "ocr-and-documents",
        "powerpoint",
        "claude-design",
        "excalidraw",
        "findmy",
        "youtube-content",
        "polymarket",
        "notion",
        "airtable",
        "linear",
    ]);
    if !cfg!(target_os = "macos") {
        expected_unavailable.extend(["apple-notes", "apple-reminders", "imessage"]);
    }
    if CATALOG.len() != 25 || SkillsStore::unavailable_ids() != expected_unavailable {
        return false;
    }
    let mut store = SkillsStore::open(home);
    if !store.set_enabled(&[
        "obsidian",
        "linear",
        "spotify",
        "google-workspace",
        "obsidian",
        "imessage",
    ]) {
        return false;
    }
    let mut expected = vec!["obsidian".to_owned(), "spotify".to_owned()];
    if cfg!(target_os = "macos") {
        expected.push("imessage".to_owned());
    }
    let persisted: Vec<String> = fs::read(home.join("skills.json"))
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    if persisted != expected || store.enabled_ids() != expected.as_slice() {
        return false;
    }
    store.reload();
    if store.enabled_ids() != expected.as_slice() {
        return false;
    }
    let chat_block = store.instruction_block(true);
    let voice_block = store.instruction_block(false);
    let chat_skills = [chat_block.as_str()];
    let voice_skills: Vec<&str> = (!voice_block.is_empty())
        .then_some(voice_block.as_str())
        .into_iter()
        .collect();
    let base_ctx = FridayContext {
        platform: current_platform(),
        chat: true,
        date: "2026-12-07",
        core: "",
        recent_sessions: &[],
        procedures: &[],
        screens: "",
        skill_blocks: &chat_skills,
        language: LanguageConfig::default(),
    };
    let chat_prompt = friday_prompt(&base_ctx);
    let voice_prompt = friday_prompt(&FridayContext {
        chat: false,
        skill_blocks: &voice_skills,
        ..base_ctx
    });
    let token = "locate Obsidian vaults";
    if !chat_prompt.contains(token) || voice_prompt.contains(token) {
        return false;
    }
    !home.join("connections.json").exists()
}
