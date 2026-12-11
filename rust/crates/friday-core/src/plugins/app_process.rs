#[cfg(target_os = "linux")]
use std::fs;
use std::path::Path;

use super::app_paths::{AppInstallRoots, installed_app_executable};
use super::index::{FRIDAY_CHAT_ID, Listing, TargetPlatform};

pub(super) fn is_friday_chat_running(target: TargetPlatform, roots: &AppInstallRoots) -> bool {
    let listing = fallback_chat_listing("0.0.0");
    let installed_exe = installed_app_executable(&listing, target, roots);
    is_chat_process_running(installed_exe.as_deref())
}

pub(super) fn fallback_chat_listing(version: &str) -> Listing {
    Listing {
        id: FRIDAY_CHAT_ID.to_owned(),
        name: "Friday Chat".to_owned(),
        author: "Kristian Vastveit".to_owned(),
        summary: String::new(),
        version: version.to_owned(),
        url: String::new(),
        sha256: String::new(),
        tools: Vec::new(),
        instructions: None,
        tick: None,
        source: None,
        app: Some("Friday Chat.app".to_owned()),
        uses: None,
        plugin: None,
        plugin_sha256: None,
        downloads: None,
        plugin_downloads: None,
    }
}

#[cfg(target_os = "linux")]
fn is_chat_process_running(installed_exe: Option<&Path>) -> bool {
    let Ok(entries) = fs::read_dir("/proc") else {
        return false;
    };
    let canonical_exe = installed_exe.and_then(|p| fs::canonicalize(p).ok());
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(pid_str) = name.to_str() else {
            continue;
        };
        if !pid_str.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let proc_dir = entry.path();
        if let Some(ref target_exe) = canonical_exe
            && let Ok(exe) = fs::read_link(proc_dir.join("exe"))
            && exe == *target_exe
        {
            return true;
        }
        if let Ok(comm) = fs::read_to_string(proc_dir.join("comm")) {
            let trimmed = comm.trim();
            if trimmed == "friday-chat" || trimmed == "friday-agents-chat" {
                return true;
            }
        }
    }
    false
}

#[cfg(windows)]
fn is_chat_process_running(_installed_exe: Option<&Path>) -> bool {
    use std::os::windows::process::CommandExt as _;
    use std::process::{Command, Stdio};
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    for image in ["Friday Chat.exe", "Friday Agents Chat.exe"] {
        let output = Command::new("tasklist")
            .args(["/FI", &format!("IMAGENAME eq {image}"), "/FO", "CSV", "/NH"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .creation_flags(CREATE_NO_WINDOW)
            .output();
        if let Ok(out) = output
            && out.status.success()
        {
            let text = String::from_utf8_lossy(&out.stdout).to_ascii_lowercase();
            if text.contains(&format!("\"{}\"", image.to_ascii_lowercase())) {
                return true;
            }
        }
    }
    false
}

#[cfg(not(any(target_os = "linux", windows)))]
fn is_chat_process_running(_installed_exe: Option<&Path>) -> bool {
    false
}
