use std::fs;
use std::path::Path;
use std::process::Stdio;
use std::sync::Arc;

use friday_updater::{
    AuthenticodeVerifier, DEFAULT_MAX_APP_UNPACKED_BYTES, EXPECTED_WINDOWS_SIGNER,
    ReleasePublicKey, unpack_app_tarball_safely,
};
use scopeguard::guard;

use super::app_paths::{AppInstallRoots, app_install_dir, installed_app_executable};
use super::download::{download_app_verified, fetch_bytes};
use super::error::PluginError;
use super::index::{Listing, TargetPlatform};
use super::validate::validate_safe_segment;

pub(super) struct AppInstallContext<'a> {
    pub http: &'a reqwest::Client,
    pub target: TargetPlatform,
    pub roots: &'a AppInstallRoots,
    pub release_key: Option<&'a ReleasePublicKey>,
    pub authenticode: &'a Arc<dyn AuthenticodeVerifier>,
}

pub(super) async fn download_and_verify_linux_tarball(
    ctx: &AppInstallContext<'_>,
    listing: &Listing,
) -> Result<Vec<u8>, PluginError> {
    validate_safe_segment(&listing.id)?;
    validate_safe_segment(&listing.version)?;
    let download = listing.resolve_download(ctx.target)?;
    let bytes = download_app_verified(ctx.http, &download.url, &download.sha256).await?;
    let sig_url = download
        .sig_url
        .clone()
        .unwrap_or_else(|| format!("{}.sig", download.url));
    let sig_bytes = fetch_bytes(ctx.http, &sig_url).await?;
    let key = ctx.release_key.ok_or_else(|| {
        PluginError::SignatureInvalid("embedded release public key is missing".to_owned())
    })?;
    key.verify_artifact(&bytes, &sig_bytes)
        .map_err(|err| PluginError::SignatureInvalid(err.to_string()))?;
    Ok(bytes)
}

pub(super) async fn install_app_artifact(
    ctx: &AppInstallContext<'_>,
    listing: &Listing,
) -> Result<(), PluginError> {
    validate_safe_segment(&listing.id)?;
    validate_safe_segment(&listing.version)?;
    match ctx.target {
        TargetPlatform::LinuxX86_64 | TargetPlatform::LinuxArm64 => {
            let bytes = download_and_verify_linux_tarball(ctx, listing).await?;
            install_linux_tarball(listing, &bytes, ctx.target, ctx.roots)
        }
        TargetPlatform::WindowsX86_64 | TargetPlatform::WindowsArm64 => {
            let download = listing.resolve_download(ctx.target)?;
            let bytes = download_app_verified(ctx.http, &download.url, &download.sha256).await?;
            install_windows_setup(listing, &bytes, ctx).await
        }
        TargetPlatform::MacosArm64 | TargetPlatform::MacosX86_64 => {
            Err(PluginError::UnsupportedPlatform {
                id: listing.id.clone(),
                target: ctx.target.key().to_owned(),
            })
        }
    }
}

pub(super) fn expected_linux_executable(listing: &Listing) -> &str {
    if listing.id == "friday-agents" {
        "friday-chat"
    } else {
        listing.id.as_str()
    }
}

pub(super) fn unpack_verified_linux_app(
    listing: &Listing,
    bytes: &[u8],
    stage_parent: &Path,
) -> Result<(tempfile::TempDir, std::path::PathBuf), PluginError> {
    fs::create_dir_all(stage_parent).map_err(|source| PluginError::Io {
        path: stage_parent.to_path_buf(),
        source,
    })?;
    let stage = tempfile::Builder::new()
        .prefix(".friday-app-stage-")
        .tempdir_in(stage_parent)
        .map_err(|source| PluginError::Io {
            path: stage_parent.to_path_buf(),
            source,
        })?;
    let tarball_path = stage.path().join("package.tar.gz");
    fs::write(&tarball_path, bytes).map_err(|source| PluginError::Io {
        path: tarball_path.clone(),
        source,
    })?;
    let extract_dir = stage.path().join("extract");
    fs::create_dir_all(&extract_dir).map_err(|source| PluginError::Io {
        path: extract_dir.clone(),
        source,
    })?;
    let unpacked_root =
        unpack_app_tarball_safely(&tarball_path, &extract_dir, DEFAULT_MAX_APP_UNPACKED_BYTES)
            .map_err(|err| PluginError::ArchiveInvalid(err.to_string()))?;

    let expected_exe = expected_linux_executable(listing);
    if !unpacked_root.join(expected_exe).is_file() {
        return Err(PluginError::ArchiveInvalid(format!(
            "archive missing executable '{expected_exe}'"
        )));
    }
    write_version_file(&unpacked_root, &listing.version)?;
    Ok((stage, unpacked_root))
}

fn install_linux_tarball(
    listing: &Listing,
    bytes: &[u8],
    target: TargetPlatform,
    roots: &AppInstallRoots,
) -> Result<(), PluginError> {
    let dest =
        app_install_dir(listing, target, roots).ok_or_else(|| PluginError::AppInstallFailed {
            id: listing.id.clone(),
            message: "HOME is not set".to_owned(),
        })?;
    let parent = dest.parent().ok_or_else(|| PluginError::AppInstallFailed {
        id: listing.id.clone(),
        message: "install path has no parent".to_owned(),
    })?;
    let (_stage, unpacked_root) = unpack_verified_linux_app(listing, bytes, parent)?;
    atomic_swap_directory(&unpacked_root, &dest)?;
    install_linux_desktop_entry(listing, &dest, expected_linux_executable(listing), roots);
    Ok(())
}

pub(super) fn install_linux_desktop_entry(
    listing: &Listing,
    dest: &Path,
    expected_exe: &str,
    roots: &AppInstallRoots,
) {
    let Some(home) = roots.home_dir.as_ref() else {
        return;
    };
    let apps_dir = home.join(".local/share/applications");
    if fs::create_dir_all(&apps_dir).is_err() {
        return;
    }
    let exe = dest.join(expected_exe);
    let desktop_name = format!("{expected_exe}.desktop");
    let source = dest.join(&desktop_name);
    let body = if let Ok(raw) = fs::read_to_string(&source) {
        raw.replace(
            &format!("Exec={expected_exe}"),
            &format!("Exec=\"{}\"", exe.display()),
        )
    } else {
        format!(
            "[Desktop Entry]\nType=Application\nName={}\nExec=\"{}\" %u\nMimeType=x-scheme-handler/friday-chat;\nTerminal=false\nCategories=Development;\nStartupWMClass=com.t3tools.T3Code\n",
            listing.name,
            exe.display()
        )
    };
    let _write = fs::write(apps_dir.join(desktop_name), body);
    #[cfg(unix)]
    {
        let bin_dir = home.join(".local/bin");
        if fs::create_dir_all(&bin_dir).is_ok() {
            let link = bin_dir.join(expected_exe);
            let _rm = fs::remove_file(&link);
            let _ln = std::os::unix::fs::symlink(&exe, &link);
        }
    }
}

async fn install_windows_setup(
    listing: &Listing,
    bytes: &[u8],
    ctx: &AppInstallContext<'_>,
) -> Result<(), PluginError> {
    let work = tempfile::Builder::new()
        .prefix("friday-app-setup-")
        .tempdir()
        .map_err(|source| PluginError::Io {
            path: std::env::temp_dir(),
            source,
        })?;
    let setup_path = work.path().join(format!("{}-setup.exe", listing.id));
    fs::write(&setup_path, bytes).map_err(|source| PluginError::Io {
        path: setup_path.clone(),
        source,
    })?;
    run_windows_setup_file(listing, &setup_path, ctx).await
}

pub(super) async fn run_windows_setup_file(
    listing: &Listing,
    setup_path: &Path,
    ctx: &AppInstallContext<'_>,
) -> Result<(), PluginError> {
    ctx.authenticode
        .verify_signer(setup_path, EXPECTED_WINDOWS_SIGNER)
        .map_err(|err| PluginError::SignatureInvalid(err.to_string()))?;

    let status = tokio::process::Command::new(setup_path)
        .arg("/S")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .await
        .map_err(|source| PluginError::Io {
            path: setup_path.to_path_buf(),
            source,
        })?;
    if !status.success() {
        return Err(PluginError::AppInstallFailed {
            id: listing.id.clone(),
            message: format!("installer exited with {status}"),
        });
    }
    let exe = installed_app_executable(listing, ctx.target, ctx.roots).ok_or_else(|| {
        PluginError::AppInstallFailed {
            id: listing.id.clone(),
            message: "installer finished but app executable was not found".to_owned(),
        }
    })?;
    if let Some(dir) = exe.parent() {
        write_version_file(dir, &listing.version)?;
    }
    Ok(())
}

pub(super) fn atomic_swap_directory(staged: &Path, dest: &Path) -> Result<(), PluginError> {
    let Some(parent) = dest.parent() else {
        return Err(PluginError::AppInstallFailed {
            id: dest.display().to_string(),
            message: "destination has no parent".to_owned(),
        });
    };
    let name = dest
        .file_name()
        .map_or_else(|| "app".to_owned(), |n| n.to_string_lossy().into_owned());
    let backup = parent.join(format!(".{name}.friday-bak.{}", std::process::id()));
    let had_existing = dest.exists();
    if had_existing {
        if backup.exists() {
            let _rm = fs::remove_dir_all(&backup);
        }
        fs::rename(dest, &backup).map_err(|source| PluginError::Io {
            path: dest.to_path_buf(),
            source,
        })?;
    }
    let restore = guard(had_existing, |restore_old| {
        if restore_old && !dest.exists() && backup.exists() {
            let _restored = fs::rename(&backup, dest);
        }
    });
    fs::rename(staged, dest).map_err(|source| PluginError::Io {
        path: dest.to_path_buf(),
        source,
    })?;
    let _defused = scopeguard::ScopeGuard::into_inner(restore);
    if had_existing {
        let _rm = fs::remove_dir_all(&backup);
    }
    Ok(())
}

pub(super) fn write_version_file(dir: &Path, version: &str) -> Result<(), PluginError> {
    let path = dir.join("VERSION");
    fs::write(&path, format!("{version}\n")).map_err(|source| PluginError::Io { path, source })
}
