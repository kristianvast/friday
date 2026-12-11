use std::collections::BTreeMap;
use std::sync::Arc;

use friday_core::plugins::{FRIDAY_CHAT_ID, Listing};
use tauri::{AppHandle, State};
#[cfg(target_os = "macos")]
use tauri_plugin_opener::OpenerExt;

use super::DashboardState;
use super::types::{AddonDto, StoreSnapshot};

pub(crate) fn build_store_snapshot(dash: &DashboardState) -> StoreSnapshot {
    let agents_added = dash.settings.agent_bridge_enabled();
    let addons = vec![AddonDto {
        id: "agents".to_owned(),
        name: "Agent Sessions".to_owned(),
        summary:
            "Your open coding agents by Friday's eyes: their questions, finishes and follow-ups."
                .to_owned(),
        added: agents_added,
    }];
    let store = dash.plugins.store();
    let mut app_versions = BTreeMap::new();
    for listing in &store {
        if let Some(version) = dash.plugins.installed_app_version(listing) {
            app_versions.insert(listing.id.clone(), version);
        }
    }
    StoreSnapshot {
        addons,
        installed: dash.plugins.installed(),
        store,
        problems: dash.plugins.problems(),
        store_problem: dash.plugins.store_problem(),
        app_versions,
        target_platform: dash.plugins.target().key().to_owned(),
    }
}

#[tauri::command]
pub(crate) fn dashboard_store_get(dash: State<'_, Arc<DashboardState>>) -> StoreSnapshot {
    build_store_snapshot(&dash)
}

#[tauri::command]
pub(crate) fn dashboard_store_toggle_addon(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    added: bool,
) -> Result<StoreSnapshot, String> {
    if id == "agents" {
        dash.settings
            .set_agent_bridge_enabled(added)
            .map_err(|e| e.to_string())?;
    }
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_store_refresh(
    dash: State<'_, Arc<DashboardState>>,
) -> Result<StoreSnapshot, String> {
    let _res = dash.plugins.refresh_store().await;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_store_install(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
    listing: Listing,
) -> Result<StoreSnapshot, String> {
    dash.plugins
        .install(&listing)
        .await
        .map_err(|e| e.to_string())?;
    if listing.id == FRIDAY_CHAT_ID {
        crate::onboarding_actions::sync_cloud_coding(&app).await;
    }
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_store_set_enabled(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
    enabled: bool,
) -> Result<StoreSnapshot, String> {
    dash.plugins
        .set_enabled(&id, enabled)
        .map_err(|e| e.to_string())?;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) fn dashboard_store_uninstall(
    dash: State<'_, Arc<DashboardState>>,
    id: String,
) -> Result<StoreSnapshot, String> {
    dash.plugins.uninstall(&id).map_err(|e| e.to_string())?;
    Ok(build_store_snapshot(&dash))
}

#[tauri::command]
pub(crate) async fn dashboard_store_open_app(
    app: AppHandle,
    dash: State<'_, Arc<DashboardState>>,
    listing: Listing,
) -> Result<(), String> {
    let app_name = listing
        .app
        .as_deref()
        .ok_or_else(|| "Extension has no desktop app bundle".to_owned())?;
    if listing.id == FRIDAY_CHAT_ID {
        let _applied = dash.plugins.apply_staged_friday_chat().await;
    }
    #[cfg(target_os = "macos")]
    {
        let path = format!("/Applications/{app_name}");
        app.opener()
            .open_path(path, None::<&str>)
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (app, app_name);
        dash.plugins.open_app(&listing).map_err(|e| e.to_string())
    }
}
