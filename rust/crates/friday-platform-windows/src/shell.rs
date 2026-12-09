use std::io::ErrorKind;
use std::path::PathBuf;

use friday_platform::PlatformError;
use windows::Win32::System::Com::CoTaskMemFree;
use windows::Win32::UI::Shell::{
    FOLDERID_Desktop, FOLDERID_Programs, KF_FLAG_DEFAULT, SHGetKnownFolderPath,
    SetCurrentProcessExplicitAppUserModelID,
};
use windows::core::{GUID, w};

use crate::win_error;

const SHORTCUT: &str = "Friday.lnk";

pub fn claim_taskbar_identity() -> Result<(), PlatformError> {
    // SAFETY: [FFI contract] The identity is a static NUL-terminated UTF-16 string.
    unsafe { SetCurrentProcessExplicitAppUserModelID(w!("com.kristianvastveit.friday")) }
        .map_err(|error| win_error("set the taskbar identity", error))
}

pub fn show_on_desktop(show: bool) -> Result<(), PlatformError> {
    let shortcut = known_folder(&FOLDERID_Desktop)?.join(SHORTCUT);
    let changed = if show {
        std::fs::copy(known_folder(&FOLDERID_Programs)?.join(SHORTCUT), &shortcut).map(drop)
    } else {
        match std::fs::remove_file(&shortcut) {
            Err(error) if error.kind() != ErrorKind::NotFound => Err(error),
            Ok(()) | Err(_) => Ok(()),
        }
    };
    changed.map_err(|error| PlatformError::failed("update the desktop shortcut", error))
}

fn known_folder(id: &GUID) -> Result<PathBuf, PlatformError> {
    // SAFETY: [FFI contract] `id` names a known folder; the shell allocates the returned string.
    let raw = unsafe { SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, None) }
        .map_err(|error| win_error("find a user folder", error))?;
    // SAFETY: [Pointer lifetime] `raw` is a NUL-terminated UTF-16 string until it is freed below.
    let path = unsafe { raw.to_string() };
    // SAFETY: [Ownership] The shell allocated `raw` with the COM allocator for the caller to free.
    unsafe { CoTaskMemFree(Some(raw.as_ptr().cast_const().cast())) };
    path.map(PathBuf::from)
        .map_err(|error| PlatformError::failed("read a user folder", error))
}
