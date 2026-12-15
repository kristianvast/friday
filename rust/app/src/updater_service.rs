use std::sync::{Arc, PoisonError};
use std::time::Duration;

use friday_core::account::Account;
use friday_core::log::Log;
use friday_core::proactive::IdleMonitor;
use friday_core::subagents::{Stage, Subagents};
use friday_updater::{
    CheckOutcome, OUTDATED_FOR_CLOUD, Updater, VerifiedRelease, load_staged_release, nudge_message,
};
use tauri::{AppHandle, Manager};
use tokio::sync::mpsc;

use crate::app_state::AppStateStore;
use crate::dashboard::DashboardState;
use crate::updater_install::{
    install_release_now, install_verified_download, pending_friday_dir, release_updater,
    stage_release_download,
};
use crate::{bridge, onboarding_bridge, voice_bridge};

const INITIAL_CHECK_DELAY: Duration = Duration::from_secs(8);
const CHECK_INTERVAL: Duration = Duration::from_secs(4 * 3600);
const AWAY_CHECK_INTERVAL: Duration = Duration::from_secs(60);
const LOCAL_UNTRUSTED_NUDGE: &str =
    "Friday Cloud runs a newer server than this build trusts. Rebuild Friday from main.";

pub(crate) fn start(
    app: &AppHandle,
    account: &Arc<Account>,
    subagents: Arc<Subagents>,
    idle: Option<Arc<IdleMonitor>>,
) {
    let (untrusted_tx, mut untrusted_rx) = mpsc::unbounded_channel::<String>();
    account.sealed().cloud().on_untrusted(move |host| {
        let _sent = untrusted_tx.send(host.to_owned());
    });

    let untrusted_app = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Some(host) = untrusted_rx.recv().await {
            Log::write(&format!("updater: sealed host '{host}' untrusted"));
            update_for_cloud(&untrusted_app).await;
        }
    });

    let startup_app = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Some(dash) = startup_app.try_state::<Arc<DashboardState>>() {
            if let Err(err) = dash.plugins.apply_staged_friday_chat().await {
                Log::write(&format!("updater: apply staged Friday Chat failed: {err}"));
            }
            if DashboardState::release_channel()
                && let Ok(current) = DashboardState::current_build()
                && let Some(staged) = load_staged_release(&pending_friday_dir(&dash.home), &current)
            {
                let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
                guard.available = Some(staged.release().clone());
            }
        }
    });

    if DashboardState::release_channel() {
        let check_app = app.clone();
        tauri::async_runtime::spawn(async move {
            tokio::time::sleep(INITIAL_CHECK_DELAY).await;
            check_and_stage(&check_app, false).await;
            let mut interval = tokio::time::interval(CHECK_INTERVAL);
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            interval.tick().await;
            loop {
                interval.tick().await;
                check_and_stage(&check_app, false).await;
            }
        });
    }

    let away_app = app.clone();
    tauri::async_runtime::spawn(async move {
        let mut interval = tokio::time::interval(AWAY_CHECK_INTERVAL);
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
        interval.tick().await;
        loop {
            interval.tick().await;
            install_when_away(&away_app, &subagents, idle.as_deref()).await;
        }
    });
}

pub(crate) async fn check_and_stage(app: &AppHandle, user_initiated: bool) {
    let Some(dash) = app.try_state::<Arc<DashboardState>>() else {
        return;
    };
    {
        let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.busy {
            return;
        }
        guard.busy = true;
        guard.error_message = None;
    }

    let outcome = match DashboardState::current_build()
        .and_then(|cur| release_updater(&dash).map(|u| (u, cur)))
    {
        Ok((updater, cur)) => updater.check(&cur).await.map(|o| (updater, cur, o)),
        Err(err) => Err(err),
    };

    let auto_update = dash.settings.auto_update();
    let mut to_stage: Option<(Updater, VerifiedRelease)> = None;
    let mut nudge: Option<String> = None;

    {
        let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
        guard.last_checked = Some("just now".to_owned());
        match outcome {
            Ok((updater, cur, CheckOutcome::UpdateAvailable(rel))) => {
                guard.status_message = format!("Friday {} is available.", rel.version);
                guard.error_message = None;
                let pending_dir = pending_friday_dir(&dash.home);
                let already_staged = load_staged_release(&pending_dir, &cur).is_some_and(|s| {
                    s.release().version == rel.version && s.release().build == rel.build
                });
                if auto_update {
                    if !already_staged {
                        to_stage = Some((updater, (*rel).clone()));
                    }
                } else if !user_initiated {
                    let key = format!("release:{}:{}", rel.version, rel.build);
                    if guard.last_notified_key.as_deref() != Some(key.as_str()) {
                        guard.last_notified_key = Some(key);
                        nudge = Some(nudge_message(&rel));
                    }
                }
                guard.available = Some(*rel);
            }
            Ok((_, _, CheckOutcome::UpToDate { .. } | CheckOutcome::Downgrade { .. })) => {
                if user_initiated {
                    "You're running the latest release of Friday."
                        .clone_into(&mut guard.status_message);
                }
                guard.error_message = None;
                guard.available = None;
            }
            Err(err) => {
                Log::write(&format!("updater: check failed: {err}"));
                if user_initiated {
                    guard.error_message = Some(err.to_string());
                    guard.status_message.clear();
                }
            }
        }
    }

    if let Some(msg) = nudge {
        deliver_nudge(app, &msg, false);
    }
    if let Some((updater, rel)) = to_stage {
        match stage_release_download(&dash, &updater, rel).await {
            Ok(dl) => {
                Log::write(&format!(
                    "updater: staged Friday {} in background",
                    dl.release().version
                ));
                let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
                guard.status_message = format!("Friday {} ready to install.", dl.release().version);
            }
            Err(err) => {
                Log::write(&format!("updater: background download failed: {err}"));
                if user_initiated {
                    let mut guard = dash.updater.lock().unwrap_or_else(PoisonError::into_inner);
                    guard.error_message = Some(err.to_string());
                    guard.status_message.clear();
                }
            }
        }
    }
    if auto_update {
        let _refresh = dash.plugins.refresh_store().await;
        if let Err(err) = dash.plugins.stage_friday_chat_update().await {
            Log::write(&format!("updater: Friday Chat stage failed: {err}"));
        }
    }

    dash.updater
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .busy = false;
}

pub(crate) async fn update_for_cloud(app: &AppHandle) {
    if !DashboardState::release_channel() {
        deliver_nudge(app, LOCAL_UNTRUSTED_NUDGE, true);
        return;
    }
    deliver_nudge(app, OUTDATED_FOR_CLOUD, true);
    let Some(dash) = app.try_state::<Arc<DashboardState>>() else {
        return;
    };
    let mut release = dash
        .updater
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .available
        .clone();
    if release.is_none() {
        check_and_stage(app, false).await;
        release.clone_from(
            &dash
                .updater
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .available,
        );
    }
    if let Some(rel) = release
        && let Err(err) = install_release_now(app, &dash, rel).await
    {
        Log::write(&format!("updater: cloud update install failed: {err}"));
    }
}

async fn install_when_away(app: &AppHandle, subagents: &Subagents, idle: Option<&IdleMonitor>) {
    let Some(dash) = app.try_state::<Arc<DashboardState>>() else {
        return;
    };
    if !dash.settings.auto_update()
        || dash
            .updater
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .busy
        || !idle.is_some_and(|m| m.is_user_away(dash.settings.agent_idle_threshold_seconds()))
        || is_in_use(app, subagents)
    {
        return;
    }

    if let Err(err) = dash.plugins.apply_staged_friday_chat().await {
        Log::write(&format!("updater: apply staged Friday Chat failed: {err}"));
    }

    let pending_dir = pending_friday_dir(&dash.home);
    if DashboardState::release_channel()
        && let Ok(current) = DashboardState::current_build()
        && let Some(staged) = load_staged_release(&pending_dir, &current)
    {
        Log::write(&format!(
            "updater: installing staged Friday {} while away",
            staged.release().version
        ));
        if let Err(err) = install_verified_download(&pending_dir, &staged) {
            Log::write(&format!("updater: away install failed: {err}"));
            return;
        }
        app.exit(0);
    }
}

pub(crate) fn try_apply_staged_on_restart(app: &AppHandle) -> bool {
    let Some(dash) = app.try_state::<Arc<DashboardState>>() else {
        return false;
    };
    if dash.plugins.has_staged_friday_chat() && !dash.plugins.is_friday_chat_running() {
        let plugins = Arc::clone(&dash.plugins);
        let _applied =
            tauri::async_runtime::block_on(async move { plugins.apply_staged_friday_chat().await });
    }
    if !DashboardState::release_channel() {
        return false;
    }
    let pending_dir = pending_friday_dir(&dash.home);
    let Ok(current) = DashboardState::current_build() else {
        return false;
    };
    let Some(staged) = load_staged_release(&pending_dir, &current) else {
        return false;
    };
    match install_verified_download(&pending_dir, &staged) {
        Ok(()) => {
            Log::write(&format!(
                "updater: applying staged Friday {} on restart",
                staged.release().version
            ));
            app.exit(0);
            true
        }
        Err(err) => {
            Log::write(&format!("updater: restart install failed: {err}"));
            false
        }
    }
}

fn is_in_use(app: &AppHandle, subagents: &Subagents) -> bool {
    if onboarding_bridge::is_needed(app)
        || voice_bridge::is_active(app)
        || !subagents.running_agents().is_empty()
    {
        return true;
    }
    subagents
        .jobs()
        .iter()
        .any(|job| matches!(job.stage, Stage::Working | Stage::Question))
}

pub(crate) fn deliver_nudge(app: &AppHandle, message: &str, force: bool) {
    if !force && (onboarding_bridge::is_needed(app) || voice_bridge::is_active(app)) {
        return;
    }
    if let Some(store) = app.try_state::<AppStateStore>() {
        let next = store.update(|s| {
            if force || s.nudge.is_empty() {
                message.clone_into(&mut s.nudge);
            }
        });
        bridge::emit_state(app, &next);
    }
}
