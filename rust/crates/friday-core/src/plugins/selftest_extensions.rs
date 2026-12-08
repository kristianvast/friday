use std::fs;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::Arc;

use serde_json::{Value, json};
use tokio::task::spawn_blocking;

use crate::home::FridayHome;
use crate::selftest::Registry;
use crate::settings::Settings;

use super::selftest::plugins_selftest;
use super::selftest_ext_archive::make_b_txt_tar_gz;
use super::selftest_ext_harness::{
    ALL_EXTENSION_IDS, CloudHandoffServices, HarmlessServices, build_local_listing, call_blocking,
    install_local_extension, resolve_extensions_repo,
};
use super::selftest_local_models::local_models_selftest;
use super::selftest_store::{agents_app_install_selftest, plugins_store_selftest};
use super::services::{DefaultHostServices, HostServices};

pub fn register_selftests(registry: &mut Registry) {
    registry.register("plugins", |ctx| {
        Box::pin(async move { plugins_selftest(&ctx.home, &ctx.settings).await })
    });
    registry.register("plugins-store", |ctx| {
        Box::pin(async move { plugins_store_selftest(&ctx.home, &ctx.settings).await })
    });
    registry.register("agents-app-install", |ctx| {
        Box::pin(
            async move { agents_app_install_selftest(&ctx.home, &ctx.settings, &ctx.args).await },
        )
    });
    registry.register("extension-call", |ctx| {
        Box::pin(async move { extension_call_selftest(&ctx.home, &ctx.settings, &ctx.args).await })
    });
    registry.register("local-models", |ctx| {
        Box::pin(async move { local_models_selftest(&ctx.home, &ctx.settings, &ctx.args).await })
    });
    registry.register("cloud-handoff", |ctx| {
        Box::pin(async move { cloud_handoff_selftest(&ctx.home, &ctx.settings, &ctx.args).await })
    });
}

async fn extension_call_selftest(home: &FridayHome, settings: &Settings, args: &[String]) -> bool {
    let Some(repo) = resolve_extensions_repo(settings, args) else {
        println!("extension-call: FAIL pass -extensionsRepo <path> or set FRIDAY_EXTENSIONS_REPO");
        return false;
    };
    let mut passed = true;
    for id in ALL_EXTENSION_IDS {
        let ext = match build_local_listing(&repo, settings, id) {
            Ok(ext) => ext,
            Err(err) => {
                println!("extension-call: FAIL {id}: {err}");
                passed = false;
                continue;
            }
        };
        let services: Arc<dyn HostServices> = if *id == "local-models" {
            Arc::new(DefaultHostServices)
        } else {
            Arc::new(HarmlessServices)
        };
        let manager = match install_local_extension(home, services, &ext).await {
            Ok(m) => m,
            Err(err) => {
                println!("extension-call: FAIL {id}: {err}");
                passed = false;
                continue;
            }
        };
        let call_ok = match *id {
            "friday-agents" => {
                call_blocking(Arc::clone(&manager), "friday_agents_tasks", json!({}))
                    .await
                    .is_some_and(|v| v.get("tasks").is_some())
            }
            "animations" => call_blocking(
                Arc::clone(&manager),
                "animations_animate",
                json!({ "request": "" }),
            )
            .await
            .is_some_and(|v| v.get("error").is_some()),
            "cloud-handoff" => call_blocking(
                Arc::clone(&manager),
                "cloud_handoff_start",
                json!({ "goal": "probe", "folder": "/tmp" }),
            )
            .await
            .is_some_and(|v| v.get("started") == Some(&json!(true))),
            "text-friday" => call_blocking(Arc::clone(&manager), "text_friday_connect", json!({}))
                .await
                .is_some_and(|v| v.get("error").is_some()),
            "local-models" => manager.problems().is_empty(),
            "pokey" => {
                manager.notify_event("pokey_status", &json!({}));
                manager.problems().is_empty() && manager.declarations(true).is_empty()
            }
            "daypad" => call_blocking(Arc::clone(&manager), "daypad_status", json!({}))
                .await
                .is_some_and(|v| v.get("date").is_some() && v.get("agenda").is_some()),
            _ => false,
        };
        let _uninstalled = manager.uninstall(id);
        println!(
            "extension-call: {} {id}",
            if call_ok { "ok" } else { "FAIL" }
        );
        if !call_ok {
            passed = false;
        }
    }
    passed
}

async fn cloud_handoff_selftest(home: &FridayHome, settings: &Settings, args: &[String]) -> bool {
    let Some(repo) = resolve_extensions_repo(settings, args) else {
        println!("cloud-handoff: FAIL pass -extensionsRepo <path> or set FRIDAY_EXTENSIONS_REPO");
        return false;
    };
    let ext = match build_local_listing(&repo, settings, "cloud-handoff") {
        Ok(ext) => ext,
        Err(err) => {
            println!("cloud-handoff: FAIL {err}");
            return false;
        }
    };
    let Ok(listener) = TcpListener::bind("127.0.0.1:0") else {
        return false;
    };
    let Ok(addr) = listener.local_addr() else {
        return false;
    };
    let changed_b64 = make_b_txt_tar_gz();
    let server = std::thread::spawn(move || {
        if let Ok((mut stream, _)) = listener.accept() {
            let mut buf = [0u8; 8192];
            let _read = stream.read(&mut buf);
            let body = json!({
                "sessionId": "selftest-session",
                "changedTarGz": changed_b64,
                "turn": { "status": "completed", "reply": "Added b.txt" }
            })
            .to_string();
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                body.len(),
                body
            );
            let _wrote = stream.write_all(resp.as_bytes());
        }
    });

    let services = Arc::new(CloudHandoffServices {
        gateway: format!("http://127.0.0.1:{}", addr.port()),
    });
    let Ok(manager) = install_local_extension(home, services, &ext).await else {
        println!("cloud-handoff: FAIL install");
        return false;
    };
    let folder = home.join("cloud-folder");
    let _created = fs::create_dir_all(&folder);
    let _wrote = fs::write(folder.join("a.txt"), "hello");
    let folder_str = folder.to_string_lossy().into_owned();
    let started = call_blocking(
        Arc::clone(&manager),
        "cloud_handoff_start",
        json!({ "goal": "Selftest: add b.txt", "folder": folder_str }),
    )
    .await;
    let m2 = Arc::clone(&manager);
    let f2 = folder_str.clone();
    let turned = spawn_blocking(move || {
        let turn_args = vec![
            "start".to_owned(),
            "unused".to_owned(),
            "Selftest: add b.txt".to_owned(),
        ];
        m2.turn("cloud-handoff", &turn_args, &f2)
    })
    .await
    .ok();
    let _joined = server.join();
    let _uninstalled = manager.uninstall("cloud-handoff");
    let b_exists = folder.join("b.txt").is_file();
    let ok = started
        .as_ref()
        .is_some_and(|v| v.get("started") == Some(&json!(true)))
        && turned
            .as_ref()
            .and_then(|v: &Value| v.pointer("/turn/threadId"))
            == Some(&json!("selftest-session"))
        && b_exists;
    println!("cloud-handoff: ok={ok} b_txt={b_exists}");
    ok
}
