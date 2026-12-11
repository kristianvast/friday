use friday_core::log::Log;
use tauri::AppHandle;
use url::Url;

use crate::{chat_bridge, onboarding_bridge, signin};

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum FridayLink {
    Auth(String),
    Restart,
    Updates,
}

pub(crate) fn classify_link(raw: &str) -> Option<FridayLink> {
    let url = Url::parse(raw.trim()).ok()?;
    if !url.scheme().eq_ignore_ascii_case("friday") {
        return None;
    }
    let host = url.host_str()?.to_ascii_lowercase();
    match host.as_str() {
        "auth" => Some(FridayLink::Auth(url.into())),
        "restart" => Some(FridayLink::Restart),
        "updates" | "update" => Some(FridayLink::Updates),
        _ => None,
    }
}

pub(crate) fn extract_friday_links(args: &[String]) -> Vec<FridayLink> {
    args.iter().filter_map(|arg| classify_link(arg)).collect()
}

pub(crate) fn handle_argv(app: &AppHandle, args: &[String]) {
    let links = extract_friday_links(args);
    Log::write(&format!(
        "links: received {} arg(s) from second instance ({} friday link(s))",
        args.len(),
        links.len()
    ));
    if links.is_empty() && !onboarding_bridge::is_needed(app) {
        chat_bridge::open_chat(app);
    }
    for link in links {
        dispatch_link(app, link);
    }
}

pub(crate) fn handle_urls(app: &AppHandle, urls: &[Url]) {
    for url in urls {
        if let Some(link) = classify_link(url.as_str()) {
            dispatch_link(app, link);
        }
    }
}

pub(crate) fn handle_startup_args(app: &AppHandle) {
    let args: Vec<String> = std::env::args().skip(1).collect();
    for link in extract_friday_links(&args) {
        dispatch_link(app, link);
    }
}

fn dispatch_link(app: &AppHandle, link: FridayLink) {
    match link {
        FridayLink::Auth(raw) => signin::handle_auth_callback(app, &raw),
        FridayLink::Restart => restart_app(app),
        FridayLink::Updates => {
            crate::dashboard::open_dashboard_window(app, Some("updates"));
        }
    }
}

pub(crate) fn restart_app(app: &AppHandle) {
    Log::write("app: restarting");
    if crate::updater_service::try_apply_staged_on_restart(app) {
        return;
    }
    let Ok(exe) = std::env::current_exe() else {
        Log::write("app: restart failed: could not resolve current executable");
        return;
    };
    let pid = std::process::id();
    if let Err(err) = spawn_relaunch_helper(&exe, pid) {
        Log::write(&format!("app: restart failed: {err}"));
        return;
    }
    app.exit(0);
}

#[cfg(unix)]
fn spawn_relaunch_helper(exe: &std::path::Path, pid: u32) -> std::io::Result<()> {
    let script = format!(
        "n=0; while kill -0 {pid} 2>/dev/null && [ $n -lt 50 ]; do n=$((n+1)); sleep 0.1; done; exec \"$1\""
    );
    let _child = std::process::Command::new("/bin/sh")
        .arg("-c")
        .arg(script)
        .arg("friday-relaunch")
        .arg(exe)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()?;
    Ok(())
}

#[cfg(windows)]
fn spawn_relaunch_helper(exe: &std::path::Path, pid: u32) -> std::io::Result<()> {
    let exe_str = exe.display().to_string().replace('\'', "''");
    let script = format!(
        "for ($i=0; $i -lt 50; $i++) {{ if (-not (Get-Process -Id {pid} -ErrorAction SilentlyContinue)) {{ break }}; Start-Sleep -Milliseconds 100 }}; Start-Process -FilePath '{exe_str}'"
    );
    let _child = std::process::Command::new("powershell")
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-Command",
            &script,
        ])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{FridayLink, classify_link, extract_friday_links};

    #[test]
    fn classifies_friday_scheme_links() {
        assert_eq!(
            classify_link("friday://auth?state=abc&refresh_token=tok"),
            Some(FridayLink::Auth(
                "friday://auth?state=abc&refresh_token=tok".to_owned()
            ))
        );
        assert_eq!(classify_link("FRIDAY://restart"), Some(FridayLink::Restart));
        assert_eq!(classify_link("friday://update"), Some(FridayLink::Updates));
        assert_eq!(classify_link("friday://updates"), Some(FridayLink::Updates));
        assert_eq!(classify_link("friday://unknown"), None);
        assert_eq!(classify_link("https://example.com/auth"), None);
        assert_eq!(classify_link("--flag"), None);
    }

    #[test]
    fn extracts_only_valid_friday_links_from_argv() {
        let args = vec![
            "/usr/bin/friday".to_owned(),
            "--some-flag".to_owned(),
            "friday://auth?state=s1&refresh_token=t1".to_owned(),
            "https://friday.vastveit.dev".to_owned(),
            "friday://restart".to_owned(),
        ];
        assert_eq!(
            extract_friday_links(&args),
            vec![
                FridayLink::Auth("friday://auth?state=s1&refresh_token=t1".to_owned()),
                FridayLink::Restart,
            ]
        );
    }
}
