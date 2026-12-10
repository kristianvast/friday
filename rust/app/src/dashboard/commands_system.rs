use std::sync::{Arc, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use friday_core::capture::INDEFINITE_PAUSE;
use friday_core::log::Log;
use friday_updater::{
    CheckOutcome, UpdatePhase, Updater, UpdaterConfig, UpdaterError, VerifiedDownload,
    VerifiedRelease,
};
use tauri::{AppHandle, State};
use tauri_plugin_opener::OpenerExt;

use super::commands_core::collect_permissions;
use super::types_system::{HelpSnapshot, PrivacySnapshot, ReleaseUpdateDto, UpdatesSnapshot};
use super::{DashboardState, platform_label, talk_key_label};

const CLA_PHRASE: &str = "I have read the CLA Document and I hereby sign the CLA";
const REPO_URL: &str = "https://github.com/kristianvast/friday";

fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}

pub(crate) fn build_privacy_snapshot(dash: &DashboardState) -> PrivacySnapshot {
    let cap = dash.capture_settings();
    PrivacySnapshot {
        platform_label: platform_label().to_owned(),
        permissions: collect_permissions(),
        capture_paused: cap.paused_at(now_epoch()),
        ignore_list: cap.ignored,
        launch_at_login: dash.settings.launch_at_login(),
        show_in_dock: dash.settings.show_in_dock(),
    }
}

pub(crate) fn build_updates_snapshot(dash: &DashboardState) -> UpdatesSnapshot {
    let version = DashboardState::current_build().map_or_else(
        |_| env!("CARGO_PKG_VERSION").to_owned(),
        |b| b.display_version(),
    );
    let state = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
    let skipped = dash.settings.skipped_update_build();
    let available = state.available.as_ref().map(|rel| ReleaseUpdateDto {
        version: rel.version.to_string(),
        build: rel.build,
        notes: rel.notes.clone(),
        url: rel.url.to_string(),
        size: rel.size,
    });
    let has_actionable = state
        .available
        .as_ref()
        .is_some_and(|rel| i64::try_from(rel.build).unwrap_or(0) != skipped);
    UpdatesSnapshot {
        version,
        channel: if cfg!(debug_assertions) {
            "local".to_owned()
        } else {
            "release".to_owned()
        },
        short_commit: String::new(),
        last_checked: state.last_checked.clone(),
        status_message: state.status_message.clone(),
        error_message: state.error_message.clone(),
        has_actionable_update: has_actionable,
        available,
        github_username: dash.settings.github_username(),
        cla_phrase: CLA_PHRASE.to_owned(),
        repo_url: REPO_URL.to_owned(),
    }
}

pub(crate) fn build_help_snapshot(dash: &DashboardState) -> HelpSnapshot {
    HelpSnapshot {
        wake_phrase: dash.settings.wake_phrase(),
        talk_key_label: talk_key_label().to_owned(),
        platform_label: platform_label().to_owned(),
    }
}

#[tauri::command]
pub(crate) fn dashboard_privacy_get(dash: State<'_, Arc<DashboardState>>) -> PrivacySnapshot {
    build_privacy_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_privacy_pause_capture(
    dash: State<'_, Arc<DashboardState>>,
    minutes: Option<i64>,
) -> PrivacySnapshot {
    let mut cap = dash.capture_settings();
    let now = now_epoch();
    cap.paused_until = Some(match minutes {
        #[expect(
            clippy::cast_precision_loss,
            reason = "pause minutes convert cleanly to seconds"
        )]
        Some(m) => now + (m.max(0) as f64) * 60.0,
        None => INDEFINITE_PAUSE,
    });
    let _saved = cap.save(&dash.home);
    build_privacy_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_privacy_set_ignore_list(
    dash: State<'_, Arc<DashboardState>>,
    entries: Vec<String>,
) -> PrivacySnapshot {
    let mut cap = dash.capture_settings();
    cap.ignored = entries
        .into_iter()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .collect();
    let _saved = cap.save(&dash.home);
    build_privacy_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_privacy_set_startup(
    dash: State<'_, Arc<DashboardState>>,
    launch_at_login: Option<bool>,
    show_in_dock: Option<bool>,
) -> Result<PrivacySnapshot, String> {
    if let Some(v) = launch_at_login {
        dash.settings
            .set_launch_at_login(v)
            .map_err(|e| e.to_string())?;
    }
    if let Some(v) = show_in_dock {
        dash.settings
            .set_show_in_dock(v)
            .map_err(|e| e.to_string())?;
        crate::platform::show_on_desktop(v);
    }
    Ok(build_privacy_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_updates_get(dash: State<'_, Arc<DashboardState>>) -> UpdatesSnapshot {
    build_updates_snapshot(&dash)
}

#[tauri::command]
pub(crate) async fn dashboard_updates_check(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<UpdatesSnapshot, String> {
    let outcome = match DashboardState::current_build()
        .and_then(|cur| release_updater(&dash).map(|u| (u, cur)))
    {
        Ok((updater, cur)) => updater.check(&cur).await,
        Err(err) => Err(err),
    };
    {
        let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
        guard.last_checked = Some("just now".to_owned());
        match outcome {
            Ok(CheckOutcome::UpdateAvailable(rel)) => {
                guard.status_message = format!("Friday {} is available.", rel.version);
                guard.error_message = None;
                guard.available = Some(*rel);
            }
            Ok(CheckOutcome::UpToDate { .. } | CheckOutcome::Downgrade { .. }) => {
                "You're running the latest release of Friday."
                    .clone_into(&mut guard.status_message);
                guard.error_message = None;
                guard.available = None;
            }
            Err(err) => {
                guard.error_message = Some(err.to_string());
                guard.status_message.clear();
            }
        }
    }
    Ok(build_updates_snapshot(&dash))
}

fn release_updater(dash: &DashboardState) -> Result<Updater, UpdaterError> {
    let base = dash.settings.custom_update_url();
    UpdaterConfig::with_embedded_key((!base.is_empty()).then_some(base.as_str()))
        .and_then(Updater::new)
}

fn set_update_status(dash: &DashboardState, phase: &UpdatePhase) {
    let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
    guard.status_message = phase.menu_title(None);
    guard.error_message = None;
}

#[tauri::command]
pub(crate) async fn dashboard_updates_install(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
) -> Result<UpdatesSnapshot, String> {
    let release = dash
        .updater
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .available
        .clone();
    let Some(release) = release else {
        return Ok(build_updates_snapshot(&dash));
    };
    match install_release(&dash, release).await {
        Ok(()) => {
            Log::write("updater: installing update, quitting");
            app.exit(0);
        }
        Err(err) => {
            Log::write(&format!("updater: install failed: {err}"));
            let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
            guard.status_message.clear();
            guard.error_message = Some(err.to_string());
        }
    }
    Ok(build_updates_snapshot(&dash))
}

async fn install_release(
    dash: &DashboardState,
    release: VerifiedRelease,
) -> Result<(), UpdaterError> {
    let updater = release_updater(dash)?;
    let staging = dash.home.path().join("updates");
    let download = updater
        .download_verified(release, &staging, |p| {
            set_update_status(
                dash,
                &UpdatePhase::Downloading {
                    downloaded: p.downloaded,
                    total: p.total,
                },
            );
        })
        .await?;
    set_update_status(dash, &UpdatePhase::Installing);
    install_download(&download)
}

#[cfg(windows)]
fn install_download(download: &VerifiedDownload) -> Result<(), UpdaterError> {
    use friday_updater::{
        DeferredWindowsInstallOptions, EXPECTED_WINDOWS_SIGNER, SystemAuthenticodeVerifier,
        schedule_deferred_windows_setup, verify_windows_setup,
    };
    let setup = verify_windows_setup(
        download,
        &SystemAuthenticodeVerifier,
        EXPECTED_WINDOWS_SIGNER,
    )?;
    schedule_deferred_windows_setup(
        &setup,
        DeferredWindowsInstallOptions::for_current_process(true),
    )
}

#[cfg(target_os = "linux")]
fn install_download(download: &VerifiedDownload) -> Result<(), UpdaterError> {
    use friday_updater::{
        LinuxInstallOptions, LinuxInstallRoots, install_linux_atomic, spawn_linux_relaunch,
    };
    let report = install_linux_atomic(
        download,
        &LinuxInstallRoots::from_env()?,
        LinuxInstallOptions::default(),
    )?;
    spawn_linux_relaunch(&report.bin_path, std::process::id())
}

#[cfg(not(any(windows, target_os = "linux")))]
fn install_download(download: &VerifiedDownload) -> Result<(), UpdaterError> {
    Err(UpdaterError::InstallFailed {
        path: download.staged_path().to_path_buf(),
        message: "in-app install runs only on Windows and Linux".to_owned(),
    })
}

#[tauri::command]
pub(crate) fn dashboard_updates_skip(dash: State<'_, Arc<DashboardState>>) -> UpdatesSnapshot {
    let build_num = dash
        .updater
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .available
        .as_ref()
        .map(|r| i64::try_from(r.build).unwrap_or(0));
    if let Some(b) = build_num {
        let _saved = dash.settings.set_skipped_update_build(b);
    }
    build_updates_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_updates_set_github_username(
    dash: State<'_, Arc<DashboardState>>,
    username: String,
) -> UpdatesSnapshot {
    let _saved = dash.settings.set_github_username(&username);
    build_updates_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_help_get(dash: State<'_, Arc<DashboardState>>) -> HelpSnapshot {
    build_help_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_help_action(app: AppHandle, action: String) {
    match action.as_str() {
        "replayOnboarding" => crate::onboarding_bridge::replay(&app),
        "quit" => app.exit(0),
        "restart" => crate::links::restart_app(&app),
        _ => {}
    }
}

#[tauri::command]
pub(crate) fn dashboard_open_url(app: AppHandle, url: String) -> Result<(), String> {
    app.opener()
        .open_url(url, None::<&str>)
        .map_err(|e| e.to_string())
}
