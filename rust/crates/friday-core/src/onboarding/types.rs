use serde::{Deserialize, Serialize};

use super::jump::JumpStep;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PreSignInStep {
    WhatIsFriday,
    WhereFridayLives,
    FridayGetsLost,
    WhereHeardAbout,
    PickLanguage,
    PickVoiceLanguage,
    OpenFriday,
    Hatched,
    SkillSelection,
    Subagents,
    ReadyToStart,
}

impl PreSignInStep {
    pub const ALL: &[Self] = &[
        Self::WhatIsFriday,
        Self::WhereFridayLives,
        Self::FridayGetsLost,
        Self::WhereHeardAbout,
        Self::PickLanguage,
        Self::PickVoiceLanguage,
        Self::OpenFriday,
        Self::Hatched,
        Self::SkillSelection,
        Self::Subagents,
        Self::ReadyToStart,
    ];

    pub fn index(self) -> usize {
        Self::ALL.iter().position(|s| *s == self).unwrap_or(0)
    }

    pub const fn to_jump_step(self) -> JumpStep {
        match self {
            Self::WhatIsFriday => JumpStep::WhatIsFriday,
            Self::WhereFridayLives => JumpStep::WhereFridayLives,
            Self::FridayGetsLost => JumpStep::FridayGetsLost,
            Self::WhereHeardAbout => JumpStep::WhereHeardAbout,
            Self::PickLanguage => JumpStep::PickLanguage,
            Self::PickVoiceLanguage => JumpStep::PickVoiceLanguage,
            Self::OpenFriday => JumpStep::OpenFriday,
            Self::Hatched => JumpStep::Hatched,
            Self::SkillSelection => JumpStep::SkillSelection,
            Self::Subagents => JumpStep::Subagents,
            Self::ReadyToStart => JumpStep::ReadyToStart,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TutorialStep {
    MicCheck,
    SpeakerCheck,
    VoiceHello,
    FridayInterview,
    DrawDemo,
    DrawHologram,
    DrawToAsk,
    FridayDrive,
    TextMode,
    EmailDraft,
    Dictation,
    EditText,
    Finale,
}

impl TutorialStep {
    pub const ALL: &[Self] = &[
        Self::MicCheck,
        Self::SpeakerCheck,
        Self::VoiceHello,
        Self::FridayInterview,
        Self::DrawDemo,
        Self::DrawHologram,
        Self::DrawToAsk,
        Self::FridayDrive,
        Self::TextMode,
        Self::EmailDraft,
        Self::Dictation,
        Self::EditText,
        Self::Finale,
    ];

    pub fn index(self) -> usize {
        Self::ALL.iter().position(|s| *s == self).unwrap_or(0)
    }

    pub const fn to_jump_step(self) -> JumpStep {
        match self {
            Self::MicCheck => JumpStep::MicCheck,
            Self::SpeakerCheck => JumpStep::SpeakerCheck,
            Self::VoiceHello => JumpStep::VoiceHello,
            Self::FridayInterview => JumpStep::FridayInterview,
            Self::DrawDemo => JumpStep::DrawDemo,
            Self::DrawHologram => JumpStep::DrawHologram,
            Self::DrawToAsk => JumpStep::DrawToAsk,
            Self::FridayDrive => JumpStep::FridayDrive,
            Self::TextMode => JumpStep::TextMode,
            Self::EmailDraft => JumpStep::EmailDraft,
            Self::Dictation => JumpStep::Dictation,
            Self::EditText => JumpStep::EditText,
            Self::Finale => JumpStep::Finale,
        }
    }

    pub const fn expected_gesture(self) -> Option<&'static str> {
        match self {
            Self::DrawDemo | Self::DrawHologram => Some("draw"),
            Self::DrawToAsk => Some("circle"),
            Self::FridayDrive => Some("drive"),
            Self::EmailDraft => Some("tap"),
            Self::Dictation => Some("dictate"),
            Self::EditText => Some("twice"),
            Self::MicCheck
            | Self::SpeakerCheck
            | Self::VoiceHello
            | Self::FridayInterview
            | Self::TextMode
            | Self::Finale => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PermissionStepKind {
    Microphone,
    ScreenRecording,
    Accessibility,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ModelPath {
    SignIn,
    Local,
    OwnKey,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum NotchCardPhase {
    SignedOut,
    PermissionIntro,
    PermissionActive,
    Ready,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", content = "step", rename_all = "camelCase")]
pub enum OnboardingStage {
    PreSignIn(PreSignInStep),
    NotchPermissions,
    TourInvite,
    Tutorial(TutorialStep),
    Completed,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InterviewLine {
    pub id: String,
    pub from_friday: bool,
    pub text: String,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FlightRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl FlightRect {
    pub fn mid_x(self) -> f64 {
        self.x + self.width / 2.0
    }

    pub fn mid_y(self) -> f64 {
        self.y + self.height / 2.0
    }

    pub fn contains_point(self, px: f64, py: f64) -> bool {
        px >= self.x && px <= self.x + self.width && py >= self.y && py <= self.y + self.height
    }
}
