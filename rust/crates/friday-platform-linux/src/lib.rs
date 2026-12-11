#![cfg(target_os = "linux")]

use std::io;
use std::sync::mpsc::Sender;

use friday_platform::{
    ActivitySource, DesktopEnv, Input, Listening, PlatformError, Screen, TalkKey, TalkKeyEvent,
    TextField,
};

mod activity;
mod activity_atspi;
mod atspi_tabs;
mod atspi_windows;
pub mod capture_visibility;
mod desktop;
mod evdev;
mod field;
mod frame;
mod hyprland;
mod kde;
mod output;
mod screencopy;
mod shortcut;

pub use evdev::EvdevTalkKey;
pub use kde::KdeShortcutTalkKey;
pub use shortcut::{InvalidShortcut, ShortcutKey, ShortcutModifiers, ShortcutTrigger};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Desktop {
    Hyprland,
    Kde,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub enum TalkKeyChoice {
    #[default]
    DesktopDefault,
    Shortcut(ShortcutTrigger),
    KeyboardDevice,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SelectedTalkKey {
    desktop: Desktop,
    choice: TalkKeyChoice,
}

impl TalkKey for SelectedTalkKey {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        match (&self.choice, self.desktop) {
            (TalkKeyChoice::DesktopDefault, Desktop::Hyprland) => hyprland::listen(events),
            (TalkKeyChoice::DesktopDefault, Desktop::Kde) => {
                KdeShortcutTalkKey::default().listen(events)
            }
            (TalkKeyChoice::Shortcut(trigger), Desktop::Kde) => {
                KdeShortcutTalkKey::new(*trigger).listen(events)
            }
            (TalkKeyChoice::Shortcut(_), Desktop::Hyprland) => Err(PlatformError::unsupported(
                "talk key",
                "global shortcut trigger is only supported on KDE Plasma",
            )),
            (TalkKeyChoice::KeyboardDevice, Desktop::Hyprland | Desktop::Kde) => {
                EvdevTalkKey::system().listen(events)
            }
        }
    }
}

impl Desktop {
    pub fn detect() -> Result<Self, PlatformError> {
        if std::env::var_os("WAYLAND_DISPLAY").is_none()
            && std::env::var_os("WAYLAND_SOCKET").is_none()
        {
            return Err(PlatformError::unsupported("desktop", "no Wayland session"));
        }
        let desktop = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default();
        desktop
            .split(':')
            .find_map(|name| {
                if name.eq_ignore_ascii_case("hyprland") {
                    Some(Self::Hyprland)
                } else if name.eq_ignore_ascii_case("kde") || name.eq_ignore_ascii_case("plasma") {
                    Some(Self::Kde)
                } else {
                    None
                }
            })
            .ok_or_else(|| PlatformError::unsupported("desktop", "expected Hyprland or KDE Plasma"))
    }

    pub fn screen(self) -> Box<dyn Screen> {
        match self {
            Self::Hyprland => Box::new(hyprland::Hyprland),
            Self::Kde => Box::new(kde::Kde),
        }
    }

    pub fn input(self) -> Box<dyn Input> {
        match self {
            Self::Hyprland => Box::new(hyprland::Hyprland),
            Self::Kde => Box::new(kde::Kde),
        }
    }

    pub fn desktop_env(self) -> Box<dyn DesktopEnv> {
        Box::new(desktop::LinuxDesktop::new(self))
    }

    pub fn activity_source(self) -> Box<dyn ActivitySource> {
        Box::new(activity::LinuxActivity::new(self))
    }

    pub fn talk_key(self) -> impl TalkKey {
        self.talk_key_with(TalkKeyChoice::DesktopDefault)
    }

    pub fn talk_key_with(self, choice: TalkKeyChoice) -> SelectedTalkKey {
        SelectedTalkKey {
            desktop: self,
            choice,
        }
    }

    pub fn text_field(self) -> impl TextField {
        field::Field
    }

    pub fn fullscreen_display_names(self) -> Vec<String> {
        match self {
            Self::Hyprland => hyprland::hyprland_fullscreen_displays(),
            Self::Kde => Vec::new(),
        }
    }

    pub fn pointer_position(self) -> Option<(f64, f64)> {
        match self {
            Self::Hyprland => hyprland::hyprland_cursor_position(),
            Self::Kde => None,
        }
    }
}

impl TalkKey for Desktop {
    fn listen(&self, events: Sender<TalkKeyEvent>) -> Result<Box<dyn Listening>, PlatformError> {
        self.talk_key_with(TalkKeyChoice::DesktopDefault)
            .listen(events)
    }
}

fn invalid(what: &'static str, detail: &'static str) -> PlatformError {
    PlatformError::failed(what, io::Error::new(io::ErrorKind::InvalidData, detail))
}
