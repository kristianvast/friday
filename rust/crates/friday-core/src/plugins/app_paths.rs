use std::fs;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use super::error::PluginError;
use super::index::{Listing, TargetPlatform};

#[derive(Debug, Clone)]
pub struct AppInstallRoots {
    pub home_dir: Option<PathBuf>,
    pub local_app_data: Option<PathBuf>,
}

impl AppInstallRoots {
    pub fn from_env() -> Self {
        let home_dir = dirs::home_dir();
        let local_app_data = std::env::var_os("LOCALAPPDATA")
            .map(PathBuf::from)
            .or_else(|| home_dir.as_ref().map(|h| h.join("AppData").join("Local")));
        Self {
            home_dir,
            local_app_data,
        }
    }
}

pub fn app_install_dir(
    listing: &Listing,
    target: TargetPlatform,
    roots: &AppInstallRoots,
) -> Option<PathBuf> {
    match target {
        TargetPlatform::LinuxX86_64 | TargetPlatform::LinuxArm64 => {
            let home = roots.home_dir.as_ref()?;
            let folder = if listing.id == "friday-agents" {
                "friday-agents"
            } else {
                &listing.id
            };
            Some(home.join(".local").join("lib").join(folder))
        }
        TargetPlatform::WindowsX86_64 | TargetPlatform::WindowsArm64 => {
            let local = roots.local_app_data.as_ref()?;
            Some(local.join("Programs").join(windows_app_folder(listing)))
        }
        TargetPlatform::MacosArm64 | TargetPlatform::MacosX86_64 => listing
            .app
            .as_deref()
            .map(|name| PathBuf::from("/Applications").join(name)),
    }
}

pub fn installed_app_executable(
    listing: &Listing,
    target: TargetPlatform,
    roots: &AppInstallRoots,
) -> Option<PathBuf> {
    match target {
        TargetPlatform::LinuxX86_64 | TargetPlatform::LinuxArm64 => {
            let dir = app_install_dir(listing, target, roots)?;
            let names: &[&str] = if listing.id == "friday-agents" {
                &["friday-chat", "friday-agents-chat"]
            } else {
                &[listing.id.as_str()]
            };
            names.iter().map(|n| dir.join(n)).find(|p| p.is_file())
        }
        TargetPlatform::WindowsX86_64 | TargetPlatform::WindowsArm64 => {
            let local = roots.local_app_data.as_ref()?;
            let folders: Vec<String> = if listing.id == "friday-agents" {
                vec!["Friday Chat".to_owned(), "Friday Agents Chat".to_owned()]
            } else {
                vec![windows_app_folder(listing)]
            };
            folders
                .into_iter()
                .map(|f| local.join("Programs").join(&f).join(format!("{f}.exe")))
                .find(|p| p.is_file())
        }
        TargetPlatform::MacosArm64 | TargetPlatform::MacosX86_64 => {
            let dir = app_install_dir(listing, target, roots)?;
            dir.exists().then_some(dir)
        }
    }
}

pub fn installed_app_version_with(
    listing: &Listing,
    target: TargetPlatform,
    roots: &AppInstallRoots,
) -> Option<String> {
    listing.app.as_deref()?;
    let exe = installed_app_executable(listing, target, roots)?;
    let dir = if exe.is_dir() {
        exe.as_path()
    } else {
        exe.parent()?
    };
    if let Ok(text) = fs::read_to_string(dir.join("VERSION")) {
        let trimmed = text.trim();
        if !trimmed.is_empty() {
            return Some(trimmed.to_owned());
        }
    }
    Some(listing.version.clone())
}

pub fn installed_app_version(listing: &Listing) -> Option<String> {
    installed_app_version_with(
        listing,
        TargetPlatform::current(),
        &AppInstallRoots::from_env(),
    )
}

pub fn open_installed_app_with(
    listing: &Listing,
    target: TargetPlatform,
    roots: &AppInstallRoots,
) -> Result<(), PluginError> {
    let exe = installed_app_executable(listing, target, roots).ok_or_else(|| {
        PluginError::AppInstallFailed {
            id: listing.id.clone(),
            message: format!("{} is not installed.", listing.name),
        }
    })?;
    let mut cmd = if target.is_macos() {
        let mut c = Command::new("/usr/bin/open");
        c.arg(&exe);
        c
    } else {
        Command::new(&exe)
    };
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|source| PluginError::Io { path: exe, source })?;
    Ok(())
}

pub fn open_installed_app(listing: &Listing) -> Result<(), PluginError> {
    open_installed_app_with(
        listing,
        TargetPlatform::current(),
        &AppInstallRoots::from_env(),
    )
}

fn windows_app_folder(listing: &Listing) -> String {
    if listing.id == "friday-agents" {
        return "Friday Chat".to_owned();
    }
    listing.app.as_deref().map_or_else(
        || listing.name.clone(),
        |raw| raw.strip_suffix(".app").unwrap_or(raw).to_owned(),
    )
}
