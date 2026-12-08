use std::collections::BTreeMap;
use std::fs;
use std::sync::Arc;
use std::time::Duration;

use crate::home::FridayHome;
use crate::settings::Settings;
use crate::subagents::FridayAgents;
use crate::subagents::desk_locate::installed_location;

use super::error::PluginError;
use super::index::TargetPlatform;
use super::manager::PluginManager;
use super::services::DefaultHostServices;
use super::validate::{expected_tool_prefix, validate_safe_segment};

pub async fn plugins_store_selftest(home: &FridayHome, settings: &Arc<Settings>) -> bool {
    let Ok(manager) = PluginManager::new(
        home.clone(),
        Arc::clone(settings),
        Arc::new(DefaultHostServices),
    ) else {
        println!("plugins-store: FAIL could not create PluginManager");
        return false;
    };
    if let Err(err) = manager.refresh_store().await {
        println!("plugins-store: FAIL refresh_store: {err}");
        return false;
    }
    let listings = manager.store();
    if listings.is_empty() {
        println!("plugins-store: FAIL live store returned no listings");
        return false;
    }
    let target = TargetPlatform::current();
    let mut passed = true;
    for listing in &listings {
        let id_ok = validate_safe_segment(&listing.id).is_ok()
            && validate_safe_segment(&listing.version).is_ok();
        let prefix = expected_tool_prefix(&listing.id);
        let tools_ok = listing.tools.iter().all(|t| t.starts_with(&prefix));
        let sha_ok =
            listing.sha256.len() == 64 && listing.sha256.bytes().all(|b| b.is_ascii_hexdigit());
        let download_note = match listing.resolve_download(target) {
            Ok(dl) => format!(
                "download={} (not loaded: live store currently holds Swift Mac binaries)",
                dl.url
            ),
            Err(PluginError::UnsupportedPlatform { target: t, .. }) => {
                format!("no {t} download in live index yet (cleanly refused)")
            }
            Err(err) => {
                passed = false;
                format!("unexpected error: {err}")
            }
        };
        if !id_ok || !tools_ok || !sha_ok {
            passed = false;
        }
        println!(
            "plugins-store: {} v{} id_ok={id_ok} tools_ok={tools_ok} sha_ok={sha_ok} {download_note}",
            listing.id, listing.version
        );
    }
    passed
}

pub(super) async fn agents_app_install_selftest(
    home: &FridayHome,
    settings: &Arc<Settings>,
    args: &[String],
) -> bool {
    let effective_settings = if let Some(url) = args.first().filter(|a| !a.starts_with('-')) {
        let mut overrides = BTreeMap::new();
        overrides.insert("pluginIndexURL".to_owned(), url.clone());
        match Settings::load(home, overrides) {
            Ok(loaded) => Arc::new(loaded),
            Err(err) => {
                println!("agents-app-install: FAIL load settings with index URL: {err}");
                return false;
            }
        }
    } else {
        Arc::clone(settings)
    };
    let Ok(manager) = PluginManager::new(
        home.clone(),
        Arc::clone(&effective_settings),
        Arc::new(DefaultHostServices),
    ) else {
        println!("agents-app-install: FAIL could not create PluginManager");
        return false;
    };
    if let Err(err) = manager.refresh_store().await {
        println!("agents-app-install: FAIL refresh_store: {err}");
        return false;
    }
    let Some(listing) = manager
        .store()
        .into_iter()
        .find(|item| item.id == "friday-agents")
    else {
        println!("agents-app-install: FAIL friday-agents listing missing from store");
        return false;
    };
    println!(
        "agents-app-install: installing {} v{} for {}",
        listing.id,
        listing.version,
        manager.target().key()
    );
    if let Err(err) = manager.install(&listing).await {
        println!("agents-app-install: FAIL install: {err}");
        return false;
    }
    let version = manager.installed_app_version(&listing);
    let loc = installed_location();
    println!("agents-app-install: installed version={version:?} location={loc:?}");
    if version.as_deref() != Some(listing.version.as_str()) || loc.is_none() {
        println!("agents-app-install: FAIL installed version or desk location mismatch");
        return false;
    }
    verify_agents_launch_and_handoff(home, &effective_settings, args).await
}

async fn verify_agents_launch_and_handoff(
    home: &FridayHome,
    settings: &Arc<Settings>,
    args: &[String],
) -> bool {
    let Some(desk) = FridayAgents::configured(settings) else {
        println!("agents-app-install: FAIL FridayAgents::configured returned None");
        return false;
    };
    let omo_before = FridayAgents::omo_installed();
    println!("agents-app-install: omo_installed_before={omo_before}");
    if !desk.ready().await {
        println!("agents-app-install: FAIL Friday Chat did not become ready");
        return false;
    }
    let agents = desk.agents().await;
    let projects = desk.projects().await;
    println!(
        "agents-app-install: ready=true agents={agents:?} projects_ok={}",
        projects.is_ok()
    );
    if agents.is_empty() || projects.is_err() {
        println!("agents-app-install: FAIL server did not answer agents/projects");
        return false;
    }
    if args.iter().any(|a| a == "--no-thread") {
        return true;
    }
    let project_dir = home.join("qa-project");
    if let Err(err) = fs::create_dir_all(&project_dir) {
        println!("agents-app-install: FAIL mkdir project: {err}");
        return false;
    }
    let folder = project_dir.to_string_lossy().into_owned();
    let launch_args = [
        "start",
        &folder,
        "--provider",
        "omo",
        "--model",
        "default",
        "Reply with the single word READY.",
    ]
    .map(str::to_owned);
    let outcome = desk.launch(&launch_args).await;
    println!(
        "agents-app-install: thread_start thread_id={} run_id={} error={}",
        outcome.thread_id, outcome.run_id, outcome.error
    );
    if outcome.thread_id.is_empty() {
        println!("agents-app-install: FAIL thread start failed");
        return false;
    }
    for step in 0..90 {
        tokio::time::sleep(Duration::from_secs(2)).await;
        let omo_now = FridayAgents::omo_installed();
        let progress = desk.check(&outcome.thread_id).await;
        if let Some(turn) = progress.turn {
            println!(
                "agents-app-install: step={step} omo_installed={omo_now} status={} reply={} error={}",
                turn.status, turn.reply, turn.error
            );
            return omo_now;
        }
        if omo_now && step >= 5 {
            println!(
                "agents-app-install: step={step} omo_installed=true running_snippet={}",
                progress.output
            );
            return true;
        }
    }
    let omo_after = FridayAgents::omo_installed();
    println!("agents-app-install: poll timeout omo_installed_after={omo_after}");
    omo_after
}
