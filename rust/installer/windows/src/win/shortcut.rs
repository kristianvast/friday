use crate::paths::{APP_NAME, APP_USER_MODEL_ID, InstallLayout, SHORTCUT_FILE_NAME};
use crate::win::SetupError;
use std::fs;
use std::io::ErrorKind;
use std::path::PathBuf;
use windows::Win32::Foundation::PROPERTYKEY;
use windows::Win32::System::Com::{
    CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx,
    CoTaskMemFree, CoUninitialize, IPersistFile, StructuredStorage::PROPVARIANT,
};
use windows::Win32::UI::Shell::PropertiesSystem::IPropertyStore;
use windows::Win32::UI::Shell::{
    FOLDERID_Desktop, IShellLinkW, KF_FLAG_DEFAULT, SHGetKnownFolderPath, ShellLink,
};
use windows::core::{GUID, HSTRING, Interface, PCWSTR};

const APP_USER_MODEL_ID_KEY: PROPERTYKEY = PROPERTYKEY {
    fmtid: GUID::from_u128(0x9F4C_2855_9F79_4B39_A8D0_E1D4_2DE1_D5F3),
    pid: 5,
};

struct ComGuard(bool);

impl Drop for ComGuard {
    fn drop(&mut self) {
        if self.0 {
            // SAFETY: `CoInitializeEx` succeeded on this thread and has not been uninitialized.
            unsafe { CoUninitialize() };
        }
    }
}

pub fn create_start_menu_shortcut(layout: &InstallLayout) -> Result<(), SetupError> {
    if let Some(parent) = layout.start_menu_shortcut.parent() {
        fs::create_dir_all(parent)
            .map_err(|err| SetupError::Registration(format!("Start Menu folder: {err}")))?;
    }

    // SAFETY: `CoInitializeEx` initializes COM for the current thread with standard STA flags.
    let hr = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
    let _com = ComGuard(hr.is_ok());

    // SAFETY: `ShellLink` CLSID implements `IShellLinkW` as an in-process COM server.
    let link: IShellLinkW = unsafe { CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER) }
        .map_err(|err| SetupError::Registration(format!("create ShellLink: {err}")))?;

    let target = HSTRING::from(layout.app_exe.as_os_str());
    let work_dir = HSTRING::from(layout.install_dir.as_os_str());
    let icon = HSTRING::from(layout.icon_file.as_os_str());
    let desc = HSTRING::from(APP_NAME);
    let lnk_path = HSTRING::from(layout.start_menu_shortcut.as_os_str());

    // SAFETY: `target` is a valid NUL-terminated UTF-16 string for the duration of the call.
    unsafe { link.SetPath(PCWSTR(target.as_ptr())) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `work_dir` is a valid NUL-terminated UTF-16 string.
    unsafe { link.SetWorkingDirectory(PCWSTR(work_dir.as_ptr())) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `icon` is a valid NUL-terminated UTF-16 string.
    unsafe { link.SetIconLocation(PCWSTR(icon.as_ptr()), 0) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `desc` is a valid NUL-terminated UTF-16 string.
    unsafe { link.SetDescription(PCWSTR(desc.as_ptr())) }
        .map_err(|err| SetupError::Registration(err.to_string()))?;

    let properties: IPropertyStore = link
        .cast()
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: The key and value are valid for the call; the store copies the value.
    unsafe {
        properties.SetValue(
            &APP_USER_MODEL_ID_KEY,
            &PROPVARIANT::from(APP_USER_MODEL_ID),
        )
    }
    .map_err(|err| SetupError::Registration(format!("shortcut taskbar identity: {err}")))?;
    // SAFETY: `properties` is a live property store of the link being built.
    unsafe { properties.Commit() }
        .map_err(|err| SetupError::Registration(format!("shortcut taskbar identity: {err}")))?;

    let persist: IPersistFile = link
        .cast()
        .map_err(|err| SetupError::Registration(err.to_string()))?;
    // SAFETY: `lnk_path` is a valid NUL-terminated UTF-16 path.
    unsafe { persist.Save(PCWSTR(lnk_path.as_ptr()), true) }
        .map_err(|err| SetupError::Registration(format!("save shortcut: {err}")))?;

    Ok(())
}

pub fn remove_shortcuts(layout: &InstallLayout) -> Result<(), SetupError> {
    for shortcut in [Some(layout.start_menu_shortcut.clone()), desktop_shortcut()]
        .into_iter()
        .flatten()
    {
        match fs::remove_file(&shortcut) {
            Ok(()) => {}
            Err(err) if err.kind() == ErrorKind::NotFound => {}
            Err(err) => return Err(SetupError::Registration(format!("remove shortcut: {err}"))),
        }
    }
    Ok(())
}

fn desktop_shortcut() -> Option<PathBuf> {
    // SAFETY: The folder id is a static GUID; the shell allocates the returned string.
    let raw = unsafe { SHGetKnownFolderPath(&FOLDERID_Desktop, KF_FLAG_DEFAULT, None) }.ok()?;
    // SAFETY: `raw` is a NUL-terminated UTF-16 string until it is freed below.
    let desktop = unsafe { raw.to_string() };
    // SAFETY: The shell allocated `raw` with the COM allocator for the caller to free.
    unsafe { CoTaskMemFree(Some(raw.as_ptr().cast_const().cast())) };
    Some(PathBuf::from(desktop.ok()?).join(SHORTCUT_FILE_NAME))
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::System::Com::STGM_READ;

    #[test]
    fn shortcut_carries_fridays_taskbar_identity() -> Result<(), Box<dyn std::error::Error>> {
        let dir = std::env::temp_dir().join(format!("friday-shortcut-{}", std::process::id()));
        let mut layout = InstallLayout::from_roots(&dir, &dir);
        layout.start_menu_shortcut = dir.join(SHORTCUT_FILE_NAME);
        create_start_menu_shortcut(&layout)?;

        // SAFETY: `CoInitializeEx` initializes COM for the current thread with standard STA flags.
        let hr = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
        let _com = ComGuard(hr.is_ok());
        // SAFETY: `ShellLink` CLSID implements `IShellLinkW` as an in-process COM server.
        let link: IShellLinkW =
            unsafe { CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER) }?;
        let saved = HSTRING::from(layout.start_menu_shortcut.as_os_str());
        let file: IPersistFile = link.cast()?;
        // SAFETY: `saved` is a valid NUL-terminated UTF-16 path.
        unsafe { file.Load(PCWSTR(saved.as_ptr()), STGM_READ) }?;
        let properties: IPropertyStore = link.cast()?;
        // SAFETY: The key is valid for the call; the store returns an owned value.
        let identity = unsafe { properties.GetValue(&APP_USER_MODEL_ID_KEY) }?;
        fs::remove_dir_all(&dir)?;

        assert_eq!(identity.to_string(), APP_USER_MODEL_ID);
        Ok(())
    }
}
