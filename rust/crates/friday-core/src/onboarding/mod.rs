pub mod catalog;
pub mod interview;
pub mod jump;
pub mod selftest;
mod selftest_flows;
pub mod state;
mod transitions;
mod tutorial;
pub mod types;

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::home::FridayHome;
use crate::memory::Memory;
use crate::settings::Settings;

pub use catalog::{LIVE_LANGUAGE_CODES, SKIP_PILLS, language_name, speech_language_code};
pub use interview::{ControlDoubleTap, InterviewPair};
pub use jump::JumpStep;
pub use state::{OnboardingState, PreSignInAdvance, flight_frame};
pub use types::{
    FlightRect, InterviewLine, ModelPath, NotchCardPhase, OnboardingStage, PermissionStepKind,
    PreSignInStep, TutorialStep,
};

#[derive(Debug, Default, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct OnboardingProgress {
    #[serde(default)]
    memory_seeded: bool,
    #[serde(default)]
    completed_at: Option<u64>,
}

#[derive(Debug, Clone)]
pub struct Onboarding {
    file: PathBuf,
    progress: OnboardingProgress,
}

impl Onboarding {
    pub fn open(home: &FridayHome) -> Self {
        Self::from_file(home.join("onboarding.json"))
    }

    pub fn from_file(file: PathBuf) -> Self {
        let progress = fs::read(&file)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<OnboardingProgress>(&bytes).ok())
            .unwrap_or_default();
        Self { file, progress }
    }

    pub fn is_needed(&self) -> bool {
        self.progress.completed_at.is_none()
    }

    pub fn memory_seeded(&self) -> bool {
        self.progress.memory_seeded
    }

    pub fn mark_memory_seeded(&mut self) -> Result<(), CoreError> {
        self.progress.memory_seeded = true;
        self.save()
    }

    pub fn mark_completed(
        &mut self,
        settings: &Settings,
        memory: &Memory,
    ) -> Result<(), CoreError> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(1, |d| d.as_secs().max(1));
        self.progress.completed_at = Some(now);
        self.save()?;
        remember_language(settings, memory);
        Ok(())
    }

    pub fn replay(&mut self) -> Result<(), CoreError> {
        self.progress.completed_at = None;
        self.save()
    }

    fn save(&self) -> Result<(), CoreError> {
        if let Some(parent) = self.file.parent() {
            fs::create_dir_all(parent).map_err(|err| CoreError::Io {
                path: parent.to_path_buf(),
                source: err,
            })?;
        }
        let bytes = serde_json::to_vec_pretty(&self.progress).map_err(|err| CoreError::Json {
            path: self.file.clone(),
            source: err,
        })?;
        let tmp = self.file.with_extension("json.tmp");
        fs::write(&tmp, &bytes).map_err(|err| CoreError::Io {
            path: tmp.clone(),
            source: err,
        })?;
        fs::rename(&tmp, &self.file).map_err(|err| CoreError::Io {
            path: self.file.clone(),
            source: err,
        })?;
        Ok(())
    }
}

pub fn remember_language(settings: &Settings, memory: &Memory) {
    let spoken = settings.spoken_language();
    let Some(name) = language_name(&spoken) else {
        return;
    };
    let core = memory.core();
    let filtered: Vec<&str> = core
        .lines()
        .filter(|line| !line.starts_with("- Language:"))
        .collect();
    memory.set_core(&filtered.join("\n"));
    let _added = memory.add(
        "core",
        &format!(
            "Language: the user speaks {name}. Always reply in {name} and never switch languages unless they ask."
        ),
        None,
        false,
    );
}

pub fn save_interview_to_memory(pairs: &[InterviewPair], memory: &Memory) {
    for (idx, pair) in pairs.iter().enumerate() {
        let answer = pair.answer.trim();
        if answer.is_empty() {
            continue;
        }
        let title = format!("Onboarding interview {}", idx + 1);
        let text = format!("Onboarding question: {}\nAnswer: {answer}", pair.question);
        let _added = memory.add("fact", &text, Some(&title), false);
    }
}

pub fn check_no_forbidden_media_in_dir(dir: &Path) -> bool {
    const FORBIDDEN: &[&str] = &[
        ".mp4",
        "AVPlayer",
        "AVURLAsset",
        "FilmURL",
        "films-onboarding/renders",
        "_FILM",
    ];
    let Ok(entries) = fs::read_dir(dir) else {
        return false;
    };
    let mut saw_source = false;
    for entry in entries.flatten() {
        let path = entry.path();
        let ext = path.extension().and_then(|e| e.to_str());
        if !matches!(ext, Some("ts" | "tsx" | "rs")) {
            continue;
        }
        saw_source = true;
        let Ok(content) = fs::read_to_string(&path) else {
            return false;
        };
        if FORBIDDEN.iter().any(|needle| content.contains(needle)) {
            return false;
        }
    }
    saw_source
}
