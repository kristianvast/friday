use std::fs;
use std::path::{Path, PathBuf};

use friday_updater::{EXPECTED_WINDOWS_SIGNER, SemanticVersion};

use crate::home::FridayHome;
use crate::log::Log;

use super::app_install::{
    AppInstallContext, atomic_swap_directory, download_and_verify_linux_tarball,
    expected_linux_executable, install_linux_desktop_entry, run_windows_setup_file,
    unpack_verified_linux_app, write_version_file,
};
use super::app_paths::{app_install_dir, installed_app_executable, installed_app_version_with};
use super::app_process::fallback_chat_listing;
use super::download::download_app_verified;
use super::error::PluginError;
use super::index::{Listing, TargetPlatform};
use super::validate::validate_safe_segment;

const PENDING_CHAT_SUBDIR: &str = "pending/friday-chat";
const STAGED_LISTING_FILE: &str = "listing.json";
const STAGED_LINUX_APP_DIR: &str = "app";
const STAGED_WINDOWS_SETUP_FILE: &str = "friday-agents-setup.exe";

pub fn staged_chat_dir(home: &FridayHome) -> PathBuf {
    home.path().join(PENDING_CHAT_SUBDIR)
}

pub fn staged_chat_version(home: &FridayHome) -> Option<String> {
    let text = fs::read_to_string(staged_chat_dir(home).join("VERSION")).ok()?;
    let trimmed = text.trim();
    (!trimmed.is_empty()).then(|| trimmed.to_owned())
}

pub fn is_newer_version(installed: &str, candidate: &str) -> bool {
    match (
        SemanticVersion::parse(installed),
        SemanticVersion::parse(candidate),
    ) {
        (Ok(inst), Ok(cand)) => cand > inst,
        _ => installed.trim() != candidate.trim(),
    }
}

pub(super) async fn stage_friday_chat_update(
    home: &FridayHome,
    ctx: &AppInstallContext<'_>,
    listing: &Listing,
) -> Result<bool, PluginError> {
    if installed_app_executable(listing, ctx.target, ctx.roots).is_none() {
        return Ok(false);
    }
    if let Some(installed) = installed_app_version_with(listing, ctx.target, ctx.roots)
        && !is_newer_version(&installed, &listing.version)
    {
        return Ok(false);
    }
    if staged_chat_version(home).as_deref() == Some(listing.version.as_str()) {
        return Ok(false);
    }

    validate_safe_segment(&listing.id)?;
    validate_safe_segment(&listing.version)?;

    let pending = staged_chat_dir(home);
    match ctx.target {
        TargetPlatform::LinuxX86_64 | TargetPlatform::LinuxArm64 => {
            let bytes = download_and_verify_linux_tarball(ctx, listing).await?;
            let (_stage, unpacked_root) = unpack_verified_linux_app(listing, &bytes, &pending)?;
            atomic_swap_directory(&unpacked_root, &pending.join(STAGED_LINUX_APP_DIR))?;
            write_staged_metadata(&pending, listing)?;
        }
        TargetPlatform::WindowsX86_64 | TargetPlatform::WindowsArm64 => {
            let download = listing.resolve_download(ctx.target)?;
            let bytes = download_app_verified(ctx.http, &download.url, &download.sha256).await?;
            fs::create_dir_all(&pending).map_err(|source| PluginError::Io {
                path: pending.clone(),
                source,
            })?;
            let tmp_setup = pending.join(format!("{STAGED_WINDOWS_SETUP_FILE}.part"));
            let final_setup = pending.join(STAGED_WINDOWS_SETUP_FILE);
            fs::write(&tmp_setup, &bytes).map_err(|source| PluginError::Io {
                path: tmp_setup.clone(),
                source,
            })?;
            if let Err(err) = ctx
                .authenticode
                .verify_signer(&tmp_setup, EXPECTED_WINDOWS_SIGNER)
            {
                let _rm = fs::remove_file(&tmp_setup);
                return Err(PluginError::SignatureInvalid(err.to_string()));
            }
            if final_setup.exists() {
                let _rm = fs::remove_file(&final_setup);
            }
            fs::rename(&tmp_setup, &final_setup).map_err(|source| PluginError::Io {
                path: final_setup,
                source,
            })?;
            write_staged_metadata(&pending, listing)?;
        }
        TargetPlatform::MacosArm64 | TargetPlatform::MacosX86_64 => {
            return Err(PluginError::UnsupportedPlatform {
                id: listing.id.clone(),
                target: ctx.target.key().to_owned(),
            });
        }
    }
    Log::write(&format!("plugins: Friday Chat {} staged", listing.version));
    Ok(true)
}

pub(super) async fn apply_staged_friday_chat_with(
    home: &FridayHome,
    ctx: &AppInstallContext<'_>,
    is_running: bool,
) -> Result<bool, PluginError> {
    if is_running {
        return Ok(false);
    }
    let pending = staged_chat_dir(home);
    let Some(staged_version) = staged_chat_version(home) else {
        return Ok(false);
    };
    let listing =
        read_staged_listing(&pending).unwrap_or_else(|| fallback_chat_listing(&staged_version));
    if let Some(installed) = installed_app_version_with(&listing, ctx.target, ctx.roots)
        && !is_newer_version(&installed, &staged_version)
    {
        let _rm = fs::remove_dir_all(&pending);
        return Ok(false);
    }

    match ctx.target {
        TargetPlatform::LinuxX86_64 | TargetPlatform::LinuxArm64 => {
            let staged_app = pending.join(STAGED_LINUX_APP_DIR);
            let expected_exe = expected_linux_executable(&listing);
            if !staged_app.join(expected_exe).is_file() {
                let _rm = fs::remove_dir_all(&pending);
                return Ok(false);
            }
            let dest = app_install_dir(&listing, ctx.target, ctx.roots).ok_or_else(|| {
                PluginError::AppInstallFailed {
                    id: listing.id.clone(),
                    message: "HOME is not set".to_owned(),
                }
            })?;
            let parent = dest.parent().ok_or_else(|| PluginError::AppInstallFailed {
                id: listing.id.clone(),
                message: "install path has no parent".to_owned(),
            })?;
            fs::create_dir_all(parent).map_err(|source| PluginError::Io {
                path: parent.to_path_buf(),
                source,
            })?;
            if atomic_swap_directory(&staged_app, &dest).is_err() {
                let stage = tempfile::Builder::new()
                    .prefix(".friday-chat-apply-")
                    .tempdir_in(parent)
                    .map_err(|source| PluginError::Io {
                        path: parent.to_path_buf(),
                        source,
                    })?;
                let local_copy = stage.path().join("app");
                copy_dir_recursive(&staged_app, &local_copy)?;
                atomic_swap_directory(&local_copy, &dest)?;
            }
            install_linux_desktop_entry(&listing, &dest, expected_exe, ctx.roots);
        }
        TargetPlatform::WindowsX86_64 | TargetPlatform::WindowsArm64 => {
            let setup_path = pending.join(STAGED_WINDOWS_SETUP_FILE);
            if !setup_path.is_file() {
                let _rm = fs::remove_dir_all(&pending);
                return Ok(false);
            }
            run_windows_setup_file(&listing, &setup_path, ctx).await?;
        }
        TargetPlatform::MacosArm64 | TargetPlatform::MacosX86_64 => {
            return Err(PluginError::UnsupportedPlatform {
                id: listing.id.clone(),
                target: ctx.target.key().to_owned(),
            });
        }
    }
    let _rm = fs::remove_dir_all(&pending);
    Log::write(&format!(
        "subagents: installed staged Friday Chat {staged_version}"
    ));
    Ok(true)
}

fn write_staged_metadata(pending: &Path, listing: &Listing) -> Result<(), PluginError> {
    let json = serde_json::to_vec_pretty(listing)
        .map_err(|err| PluginError::InvalidIndex(err.to_string()))?;
    let listing_path = pending.join(STAGED_LISTING_FILE);
    fs::write(&listing_path, json).map_err(|source| PluginError::Io {
        path: listing_path,
        source,
    })?;
    write_version_file(pending, &listing.version)
}

fn read_staged_listing(pending: &Path) -> Option<Listing> {
    let bytes = fs::read(pending.join(STAGED_LISTING_FILE)).ok()?;
    serde_json::from_slice(&bytes).ok()
}

fn copy_dir_recursive(src: &Path, dst: &Path) -> Result<(), PluginError> {
    fs::create_dir_all(dst).map_err(|source| PluginError::Io {
        path: dst.to_path_buf(),
        source,
    })?;
    for entry in fs::read_dir(src).map_err(|source| PluginError::Io {
        path: src.to_path_buf(),
        source,
    })? {
        let entry = entry.map_err(|source| PluginError::Io {
            path: src.to_path_buf(),
            source,
        })?;
        let src_path = entry.path();
        let dst_path = dst.join(entry.file_name());
        let file_type = entry.file_type().map_err(|source| PluginError::Io {
            path: src_path.clone(),
            source,
        })?;
        if file_type.is_dir() {
            copy_dir_recursive(&src_path, &dst_path)?;
        } else if file_type.is_file() {
            fs::copy(&src_path, &dst_path).map_err(|source| PluginError::Io {
                path: dst_path.clone(),
                source,
            })?;
            #[cfg(unix)]
            if let Ok(meta) = fs::metadata(&src_path) {
                let _perm = fs::set_permissions(&dst_path, meta.permissions());
            }
        }
    }
    Ok(())
}
