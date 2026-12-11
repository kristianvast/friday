#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod app_state;
mod bridge;
mod chat_bridge;
mod chat_commands;
mod console;
mod cursor_halo;
mod dashboard;
mod ink_events;
mod ink_overlay;
mod island;
mod island_head_windows;
mod island_heads;
mod island_hoop;
mod island_placement;
mod lasso_overlay;
mod launch_at_login;
mod links;
mod onboarding_actions;
mod onboarding_bridge;
mod onboarding_window;
mod overlay_window;
mod platform;
mod selftest;
mod signin;
mod tray;
mod updater_install;
mod updater_service;
mod voice_bridge;
mod writer_bridge;
mod writer_overlay;

use std::sync::Arc;

use friday_core::account::Account;
use friday_core::home::FridayHome;
use friday_core::log::Log;
use friday_core::settings::{Settings, parse_cli_overrides};
use tauri::Manager;
use tauri_plugin_deep_link::DeepLinkExt;

/// NVIDIA's EGL turns on explicit sync for the window's surface; GTK then
/// commits a buffer without an acquire point and the compositor ends the
/// connection (Wayland error 71). Other drivers ignore the switch.
#[cfg(target_os = "linux")]
fn disable_nvidia_explicit_sync() {
    const SWITCH: &str = "__NV_DISABLE_EXPLICIT_SYNC";
    if std::env::var_os(SWITCH).is_none() {
        // SAFETY: called first in `main`, before any other thread can read the environment.
        unsafe { std::env::set_var(SWITCH, "1") };
    }
}

fn maybe_run_mcp() -> Option<i32> {
    if std::env::args().nth(1).as_deref() != Some("--mcp") {
        return None;
    }
    let home = match FridayHome::resolve() {
        Ok(home) => home,
        Err(err) => {
            eprintln!("mcp: failed to resolve FRIDAY_HOME: {err}");
            return Some(1);
        }
    };
    Some(friday_core::mcp::run_cli(home))
}

fn maybe_run_selftest() -> Option<i32> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let flag = args.iter().position(|arg| arg == "--selftest")?;
    console::attach_parent();
    let name = args.get(flag + 1).map_or("", String::as_str);
    let mut forwarded = Vec::with_capacity(args.len().saturating_sub(2));
    for (idx, arg) in args.iter().enumerate() {
        if idx != flag && idx != flag + 1 {
            forwarded.push(arg.clone());
        }
    }
    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(rt) => rt,
        Err(err) => {
            eprintln!("failed to start tokio runtime for selftest: {err}");
            println!("SELFTEST FAIL {name}");
            return Some(1);
        }
    };
    let mut registry = friday_core::selftest::Registry::with_builtins();
    selftest::register(&mut registry);
    Some(runtime.block_on(registry.run(name, &forwarded)))
}

#[expect(
    clippy::too_many_lines,
    reason = "Tauri command handler registration table"
)]
fn main() -> tauri::Result<()> {
    #[cfg(target_os = "linux")]
    disable_nvidia_explicit_sync();
    if let Some(code) = maybe_run_mcp() {
        std::process::exit(code);
    }
    if let Some(code) = maybe_run_selftest() {
        std::process::exit(code);
    }
    // Raw device events make Windows skip Friday's own keyboard hook while a Friday window is
    // in front, so right Ctrl would be dead there.
    tauri::Builder::default()
        .device_event_filter(tauri::DeviceEventFilter::Always)
        .plugin(tauri_plugin_single_instance::init(|app, args, _cwd| {
            links::handle_argv(app, &args);
        }))
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_deep_link::init())
        .invoke_handler(tauri::generate_handler![
            island::set_interactive,
            island::island_get_env,
            island::island_set_frame,
            island::island_save_placement,
            island::island_pointer_grab,
            island::island_hoop_command,
            chat_commands::chat_turn_start,
            chat_commands::chat_turn_cancel,
            chat_commands::chat_tool_declarations,
            chat_commands::chat_tool_label,
            chat_commands::chat_tool_run,
            chat_commands::chat_context,
            chat_commands::chat_store_load,
            chat_commands::chat_store_write,
            chat_commands::chat_store_delete,
            chat_commands::chat_sync_island,
            chat_commands::chat_learn,
            chat_commands::chat_consolidate,
            writer_bridge::writer_state,
            writer_bridge::writer_submit,
            writer_bridge::writer_cancel,
            writer_bridge::writer_dictate_cancel,
            writer_bridge::writer_draft_changed,
            onboarding_bridge::onboarding_state,
            onboarding_bridge::onboarding_action,
            onboarding_bridge::onboarding_voice_preview,
            onboarding_bridge::onboarding_speaker_test,
            dashboard::commands_core::dashboard_home,
            dashboard::commands_core::dashboard_timeline_get,
            dashboard::commands_core::dashboard_reminders_get,
            dashboard::commands_core::dashboard_reminders_cancel,
            dashboard::commands_core::dashboard_reminders_update,
            dashboard::commands_memory::dashboard_memory_get,
            dashboard::commands_memory::dashboard_memory_save_core,
            dashboard::commands_memory::dashboard_memory_update,
            dashboard::commands_memory::dashboard_memory_delete,
            dashboard::commands_memory::dashboard_memory_dream,
            dashboard::commands_memory::dashboard_memory_open_folder,
            dashboard::commands_friday::dashboard_voice_get,
            dashboard::commands_friday::dashboard_voice_update,
            dashboard::commands_friday::dashboard_appearance_get,
            dashboard::commands_friday::dashboard_appearance_update,
            dashboard::commands_store::dashboard_store_get,
            dashboard::commands_store::dashboard_store_toggle_addon,
            dashboard::commands_store::dashboard_store_refresh,
            dashboard::commands_store::dashboard_store_install,
            dashboard::commands_store::dashboard_store_set_enabled,
            dashboard::commands_store::dashboard_store_uninstall,
            dashboard::commands_store::dashboard_store_open_app,
            dashboard::commands_connections::dashboard_connections_get,
            dashboard::commands_connections::dashboard_connections_add_server,
            dashboard::commands_connections::dashboard_connections_toggle_server,
            dashboard::commands_connections::dashboard_connections_remove_server,
            dashboard::commands_connections::dashboard_connections_toggle_skill,
            dashboard::commands_connections::dashboard_connections_calendar_connect,
            dashboard::commands_connections::dashboard_connections_calendar_disconnect,
            dashboard::commands_connections::dashboard_connections_github_save,
            dashboard::commands_connections::dashboard_connections_github_disconnect,
            dashboard::commands_agents::dashboard_agents_get,
            dashboard::commands_agents::dashboard_agents_update,
            dashboard::commands_account::dashboard_account_get,
            dashboard::commands_account::dashboard_account_update_provider,
            dashboard::commands_account::dashboard_account_test_provider,
            dashboard::commands_account::dashboard_account_sign_in,
            dashboard::commands_account::dashboard_account_sign_out,
            dashboard::commands_account::dashboard_account_check_access,
            dashboard::commands_account::dashboard_account_save_gateway,
            dashboard::commands_account::dashboard_account_cloud_context,
            dashboard::commands_account::dashboard_account_create_token,
            dashboard::commands_account::dashboard_account_send_invite,
            dashboard::commands_system::dashboard_privacy_get,
            dashboard::commands_system::dashboard_privacy_pause_capture,
            dashboard::commands_system::dashboard_privacy_set_ignore_list,
            dashboard::commands_system::dashboard_privacy_set_startup,
            dashboard::commands_system::dashboard_updates_get,
            dashboard::commands_system::dashboard_updates_check,
            dashboard::commands_system::dashboard_updates_install,
            dashboard::commands_system::dashboard_updates_skip,
            dashboard::commands_system::dashboard_updates_set_github_username,
            dashboard::commands_system::dashboard_help_get,
            dashboard::commands_system::dashboard_help_action,
            dashboard::commands_system::dashboard_open_url,
        ])
        .setup(setup_app)
        .run(tauri::generate_context!())
}

fn setup_app(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    let home = FridayHome::resolve().map_err(std::io::Error::other)?;
    Log::init(&home);
    platform::claim_taskbar_identity();
    let cli_args: Vec<String> = std::env::args().skip(1).collect();
    let overrides = parse_cli_overrides(&cli_args);
    let settings = Arc::new(Settings::load(&home, overrides).map_err(std::io::Error::other)?);
    let account = Arc::new(
        Account::from_home_and_settings(&home, Arc::clone(&settings))
            .map_err(std::io::Error::other)?,
    );
    let initial_state = app_state::AppState::from_settings(&settings);
    cursor_halo::init(app.handle());
    island_hoop::init(app.handle());
    chat_bridge::init(app.handle(), &home, &settings, &account)?;
    writer_bridge::init(app.handle(), &home, &settings, &account)?;
    onboarding_bridge::init(app.handle(), &home, &settings, &account);
    dashboard::init(app.handle(), &home, &settings, &account)?;
    voice_bridge::init(app.handle(), &settings, &account)?;
    let subagents = Arc::new(friday_core::subagents::Subagents::for_home(
        &home,
        Arc::clone(&settings),
    ));
    let mut idle_monitor = None;
    if let Ok(host) = platform::Host::connect() {
        let screen = Arc::new(friday_core::screen::ScreenService::new(
            host.screen_arc(),
            Arc::new(friday_core::screen::LassoState::default()),
        ));
        subagents.set_screenshot(Some(screen));
        idle_monitor = Some(Arc::new(friday_core::proactive::IdleMonitor::new(
            host.activity_arc(),
        )));
    }
    let head_mgr = island_head_windows::IslandHeadManager::new(app.handle().clone(), &subagents);
    subagents.start();
    let cloud_coding = Arc::new(friday_core::cloud_coding::CloudCodingController::new(
        Arc::clone(&account),
        home.clone(),
    ));
    let initial_coding = Arc::clone(&cloud_coding);
    let initial_signed_in = account.is_signed_in();
    tauri::async_runtime::spawn(async move {
        initial_coding.sync_for_signed_in(initial_signed_in).await;
    });
    app.manage(Arc::clone(&cloud_coding));
    app.manage(head_mgr);
    app.manage(home);
    app.manage(settings);
    app.manage(Arc::clone(&account));
    app.manage(app_state::AppStateStore::new(initial_state));

    bridge::install_listeners(app.handle());
    tray::install(app.handle(), &account.state());
    updater_service::start(app.handle(), &account, Arc::clone(&subagents), idle_monitor);

    let mut account_rx = account.subscribe_state();
    let tray_app = app.handle().clone();
    let watch_coding = Arc::clone(&cloud_coding);
    tauri::async_runtime::spawn(async move {
        while account_rx.changed().await.is_ok() {
            let next = account_rx.borrow_and_update().clone();
            tray::update_menu(&tray_app, &next);
            watch_coding.sync_for_signed_in(next.has_credentials).await;
        }
    });

    let deep_link_app = app.handle().clone();
    app.deep_link().on_open_url(move |event| {
        links::handle_urls(&deep_link_app, &event.urls());
    });

    island::open(app.handle())?;
    onboarding_bridge::maybe_open_on_launch(app.handle(), &cli_args);
    links::handle_startup_args(app.handle());
    Log::write("app: launched (inactive)");
    Ok(())
}
