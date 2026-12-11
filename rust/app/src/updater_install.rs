use std::path::{Path, PathBuf};
use std::sync::PoisonError;

use friday_core::home::FridayHome;
use friday_core::log::Log;
use friday_updater::{
    UpdatePhase, Updater, UpdaterConfig, UpdaterError, VerifiedDownload, VerifiedRelease,
    load_staged_release, write_staged_release,
};
use tauri::AppHandle;

use crate::dashboard::DashboardState;

pub(crate) fn pending_friday_dir(home: &FridayHome) -> PathBuf {
    home.path().join("pending").join("friday")
}

pub(crate) fn release_updater(dash: &DashboardState) -> Result<Updater, UpdaterError> {
    let base = dash.settings.custom_update_url();
    UpdaterConfig::with_embedded_key((!base.is_empty()).then_some(base.as_str()))
        .and_then(Updater::new)
}

pub(crate) fn set_update_status(dash: &DashboardState, phase: &UpdatePhase) {
    let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
    guard.status_message = phase.menu_title(None);
    guard.error_message = None;
}

pub(crate) async fn stage_release_download(
    dash: &DashboardState,
    updater: &Updater,
    release: VerifiedRelease,
) -> Result<VerifiedDownload, UpdaterError> {
    let pending_dir = pending_friday_dir(&dash.home);
    let download = updater
        .download_verified(release, &pending_dir, |p| {
            set_update_status(
                dash,
                &UpdatePhase::Downloading {
                    downloaded: p.downloaded,
                    total: p.total,
                },
            );
        })
        .await?;
    write_staged_release(&pending_dir, &download)?;
    Ok(download)
}

pub(crate) async fn install_release_now(
    app: &AppHandle,
    dash: &DashboardState,
    release: VerifiedRelease,
) -> Result<(), UpdaterError> {
    let pending_dir = pending_friday_dir(&dash.home);
    let current = DashboardState::current_build()?;
    let download = match load_staged_release(&pending_dir, &current) {
        Some(staged)
            if staged.release().version == release.version
                && staged.release().build == release.build =>
        {
            staged
        }
        _ => {
            let updater = release_updater(dash)?;
            stage_release_download(dash, &updater, release).await?
        }
    };
    set_update_status(dash, &UpdatePhase::Installing);
    let _chat = dash.plugins.apply_staged_friday_chat().await;
    install_verified_download(&pending_dir, &download)?;
    Log::write("updater: installing update, quitting");
    app.exit(0);
    Ok(())
}

#[cfg(windows)]
pub(crate) fn install_verified_download(
    pending_dir: &Path,
    download: &VerifiedDownload,
) -> Result<(), UpdaterError> {
    use friday_updater::{
        DeferredWindowsInstallOptions, EXPECTED_WINDOWS_SIGNER, SystemAuthenticodeVerifier,
        clear_staged_metadata, schedule_deferred_windows_setup, verify_windows_setup,
    };
    let setup = verify_windows_setup(
        download,
        &SystemAuthenticodeVerifier,
        EXPECTED_WINDOWS_SIGNER,
    )?;
    clear_staged_metadata(pending_dir);
    schedule_deferred_windows_setup(
        &setup,
        DeferredWindowsInstallOptions::for_current_process(true),
    )
}

#[cfg(target_os = "linux")]
pub(crate) fn install_verified_download(
    pending_dir: &Path,
    download: &VerifiedDownload,
) -> Result<(), UpdaterError> {
    use friday_updater::{
        LinuxInstallOptions, LinuxInstallRoots, clear_staged_release, install_linux_atomic,
        spawn_linux_relaunch,
    };
    let report = install_linux_atomic(
        download,
        &LinuxInstallRoots::from_env()?,
        LinuxInstallOptions::default(),
    )?;
    clear_staged_release(pending_dir);
    spawn_linux_relaunch(&report.bin_path, std::process::id())
}

#[cfg(not(any(windows, target_os = "linux")))]
pub(crate) fn install_verified_download(
    pending_dir: &Path,
    download: &VerifiedDownload,
) -> Result<(), UpdaterError> {
    let _ = pending_dir;
    Err(UpdaterError::InstallFailed {
        path: download.staged_path().to_path_buf(),
        message: "in-app install is not available on this system yet".to_owned(),
    })
}
