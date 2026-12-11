#![cfg(target_os = "windows")]

mod activity;
mod activity_uia;
pub mod capture_visibility;
mod desktop;
mod display;
mod field;
mod field_sel;
mod input;
mod island_support;
mod screen;
mod shell;
mod tabs;
mod talk_key;

pub use activity::WindowsActivity;
pub use desktop::WindowsDesktop;
pub use field::WindowsField;
pub use input::WindowsInput;
pub use island_support::{fullscreen_display_names, pointer_and_primary_button, reduce_motion};
pub use screen::WindowsScreen;
pub use shell::{claim_taskbar_identity, show_on_desktop};
pub use talk_key::WindowsTalkKey;

use friday_platform::PlatformError;
use windows::Win32::Foundation::E_ACCESSDENIED;
use windows::core::Error;

fn win_error(what: &'static str, source: Error) -> PlatformError {
    if source.code() == E_ACCESSDENIED {
        PlatformError::Denied { what }
    } else {
        PlatformError::failed(what, source)
    }
}
