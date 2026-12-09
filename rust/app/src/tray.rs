use friday_core::account::{AccountState, Readiness};
use friday_core::log::Log;
use tauri::image::Image;
use tauri::menu::{Menu, MenuBuilder, MenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, WebviewWindow, Wry};

use crate::{chat_bridge, dashboard, links, onboarding_bridge, signin};

pub(crate) const TRAY_ID: &str = "friday-tray";
const ID_CHAT: &str = "tray-chat";
const ID_DASHBOARD: &str = "tray-dashboard";
const ID_ONBOARDING: &str = "tray-onboarding";
const ID_STATUS: &str = "tray-account-status";
const ID_SIGN_IN: &str = "tray-sign-in";
const ID_SIGN_OUT: &str = "tray-sign-out";
const ID_RESTART: &str = "tray-restart";
const ID_QUIT: &str = "tray-quit";

const ICON_BYTES: &[u8] = include_bytes!("../icons/32x32.png");
const WINDOW_ICON_BYTES: &[u8] = include_bytes!("../icons/128x128@2x.png");

pub(crate) fn set_window_icon(window: &WebviewWindow) {
    match Image::from_bytes(WINDOW_ICON_BYTES).and_then(|icon| window.set_icon(icon)) {
        Ok(()) => {}
        Err(err) => Log::write(&format!("app: window icon not set: {err}")),
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct TrayMenuModel {
    pub(crate) status_label: String,
    pub(crate) auth_id: &'static str,
    pub(crate) auth_label: &'static str,
    pub(crate) auth_enabled: bool,
}

impl TrayMenuModel {
    pub(crate) fn from_account(state: &AccountState) -> Self {
        let status_label = match state.readiness {
            Readiness::GatewayNotConfigured => "Friday gateway is not configured".to_owned(),
            Readiness::SignedOut => "Signed out".to_owned(),
            Readiness::Waitlisted => match &state.email {
                Some(email) => format!("Signed in as {email} (waitlisted)"),
                None => "Signed in (waitlisted)".to_owned(),
            },
            Readiness::Ready => match &state.email {
                Some(email) => format!("Signed in as {email}"),
                None => "Signed in".to_owned(),
            },
        };
        if state.signed_in() {
            Self {
                status_label,
                auth_id: ID_SIGN_OUT,
                auth_label: "Sign Out",
                auth_enabled: true,
            }
        } else {
            Self {
                status_label,
                auth_id: ID_SIGN_IN,
                auth_label: "Sign In…",
                auth_enabled: state.gateway_configured(),
            }
        }
    }
}

pub(crate) fn build_menu(app: &AppHandle, state: &AccountState) -> tauri::Result<Menu<Wry>> {
    let model = TrayMenuModel::from_account(state);
    let chat_item = MenuItem::with_id(app, ID_CHAT, "Chat", true, None::<&str>)?;
    let dashboard_item = MenuItem::with_id(app, ID_DASHBOARD, "Dashboard", true, None::<&str>)?;
    let onboarding_item =
        MenuItem::with_id(app, ID_ONBOARDING, "Run Onboarding", true, None::<&str>)?;
    let status_item = MenuItem::with_id(app, ID_STATUS, &model.status_label, false, None::<&str>)?;
    let auth_item = MenuItem::with_id(
        app,
        model.auth_id,
        model.auth_label,
        model.auth_enabled,
        None::<&str>,
    )?;
    let restart_item = MenuItem::with_id(app, ID_RESTART, "Restart Friday", true, None::<&str>)?;
    let quit_item = MenuItem::with_id(app, ID_QUIT, "Quit", true, None::<&str>)?;

    MenuBuilder::new(app)
        .item(&chat_item)
        .item(&dashboard_item)
        .item(&onboarding_item)
        .separator()
        .item(&status_item)
        .item(&auth_item)
        .separator()
        .item(&restart_item)
        .item(&quit_item)
        .build()
}

pub(crate) fn install(app: &AppHandle, initial: &AccountState) {
    let menu = match build_menu(app, initial) {
        Ok(menu) => menu,
        Err(err) => {
            Log::write(&format!("tray: failed to build menu: {err}"));
            return;
        }
    };
    let mut builder = TrayIconBuilder::with_id(TRAY_ID)
        .tooltip("Friday")
        .menu(&menu)
        .show_menu_on_left_click(true)
        .on_menu_event(|app, event| handle_menu_event(app, event.id().as_ref()));

    match Image::from_bytes(ICON_BYTES) {
        Ok(icon) => builder = builder.icon(icon),
        Err(err) => Log::write(&format!("tray: failed to decode icon: {err}")),
    }

    match builder.build(app) {
        Ok(_tray) => Log::write("tray: installed"),
        Err(err) => {
            Log::write(&format!(
                "tray: unavailable ({err}); continuing without tray icon"
            ));
        }
    }
}

pub(crate) fn update_menu(app: &AppHandle, state: &AccountState) {
    let Some(tray) = app.tray_by_id(TRAY_ID) else {
        return;
    };
    match build_menu(app, state) {
        Ok(menu) => {
            if let Err(err) = tray.set_menu(Some(menu)) {
                Log::write(&format!("tray: failed to update menu: {err}"));
            }
        }
        Err(err) => Log::write(&format!("tray: failed to rebuild menu: {err}")),
    }
}

fn handle_menu_event(app: &AppHandle, id: &str) {
    match id {
        ID_CHAT => chat_bridge::open_chat(app),
        ID_DASHBOARD => dashboard::open_dashboard_window(app, None),
        ID_ONBOARDING => onboarding_bridge::replay(app),
        ID_SIGN_IN => signin::start_sign_in(app),
        ID_SIGN_OUT => signin::sign_out(app),
        ID_RESTART => links::restart_app(app),
        ID_QUIT => {
            Log::write("app: quitting");
            app.exit(0);
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use friday_core::account::{AccountState, GatewayMode, Readiness};

    use super::{ID_SIGN_IN, ID_SIGN_OUT, TrayMenuModel};

    fn state(readiness: Readiness, email: Option<&str>) -> AccountState {
        AccountState {
            readiness,
            gateway_mode: GatewayMode::FridayCloudSealed,
            has_credentials: matches!(readiness, Readiness::Ready | Readiness::Waitlisted),
            email: email.map(str::to_owned),
            invites: None,
        }
    }

    #[test]
    fn signed_out_shows_enabled_sign_in() {
        let model = TrayMenuModel::from_account(&state(Readiness::SignedOut, None));
        assert_eq!(model.auth_id, ID_SIGN_IN);
        assert!(model.auth_enabled);
        assert_eq!(model.status_label, "Signed out");
    }

    #[test]
    fn unconfigured_gateway_disables_sign_in() {
        let model = TrayMenuModel::from_account(&state(Readiness::GatewayNotConfigured, None));
        assert_eq!(model.auth_id, ID_SIGN_IN);
        assert!(!model.auth_enabled);
    }

    #[test]
    fn ready_with_email_shows_sign_out_and_email() {
        let model = TrayMenuModel::from_account(&state(Readiness::Ready, Some("a@b.no")));
        assert_eq!(model.auth_id, ID_SIGN_OUT);
        assert!(model.auth_enabled);
        assert_eq!(model.status_label, "Signed in as a@b.no");
    }

    #[test]
    fn waitlisted_shows_sign_out_and_waitlist_status() {
        let model = TrayMenuModel::from_account(&state(Readiness::Waitlisted, Some("a@b.no")));
        assert_eq!(model.auth_id, ID_SIGN_OUT);
        assert!(model.auth_enabled);
        assert!(model.status_label.contains("waitlisted"));
    }
}
