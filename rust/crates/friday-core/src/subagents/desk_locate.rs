use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use crate::settings::Settings;

use super::desk::{DEFAULT_READY_POLL, FridayAgents};
use super::desk_process::ProcessCommandRunner;
use super::types::AgentsLocation;

pub(super) fn configured_desk(settings: &Settings) -> Option<FridayAgents> {
    let agents_home = expand_tilde(&settings.agents_home());
    let mut env = BTreeMap::new();
    env.insert(
        "T3CODE_HOME".to_owned(),
        agents_home.to_string_lossy().into_owned(),
    );
    if let Some(loc) = installed_location() {
        if loc.is_electron {
            env.insert("ELECTRON_RUN_AS_NODE".to_owned(), "1".to_owned());
        }
        let exe = loc.executable.to_string_lossy().into_owned();
        let bin = loc.bin_script.to_string_lossy().into_owned();
        return Some(FridayAgents {
            command: vec![exe.clone(), bin],
            launch: vec![exe],
            env,
            runner: Arc::new(ProcessCommandRunner),
            ready_poll: DEFAULT_READY_POLL,
            ready_attempts: 180,
        });
    }
    let script = dev_bin_script(settings)?;
    let root = expand_tilde(&settings.agents_path());
    let launch_script = root.join("apps/desktop/scripts/start-electron.mjs");
    Some(FridayAgents {
        command: vec!["node".to_owned(), script.to_string_lossy().into_owned()],
        launch: vec![
            "node".to_owned(),
            launch_script.to_string_lossy().into_owned(),
        ],
        env,
        runner: Arc::new(ProcessCommandRunner),
        ready_poll: DEFAULT_READY_POLL,
        ready_attempts: 180,
    })
}

pub fn installed_location() -> Option<AgentsLocation> {
    installed_candidates()
        .into_iter()
        .find(|loc| loc.executable.is_file() && bin_script_available(&loc.bin_script))
}

fn bin_script_available(bin_script: &Path) -> bool {
    if bin_script.is_file() {
        return true;
    }
    bin_script
        .ancestors()
        .find(|p| p.extension().is_some_and(|e| e == "asar"))
        .is_some_and(Path::is_file)
}

pub fn dev_bin_script(settings: &Settings) -> Option<PathBuf> {
    let root = expand_tilde(&settings.agents_path());
    let script = root.join("apps/server/dist/bin.mjs");
    script.is_file().then_some(script)
}

pub fn omo_installed() -> bool {
    if let Ok(override_bin) = std::env::var("FRIDAY_OMO_BIN")
        && !override_bin.trim().is_empty()
    {
        return Path::new(override_bin.trim()).is_file();
    }
    let Some(home) = dirs::home_dir() else {
        return false;
    };
    let mut candidates = vec![
        home.join(".local/bin/omo"),
        home.join(".local/bin/omo.exe"),
        PathBuf::from("/opt/homebrew/bin/omo"),
        PathBuf::from("/usr/local/bin/omo"),
    ];
    if let Some(local_app) = std::env::var_os("LOCALAPPDATA") {
        candidates.push(PathBuf::from(local_app).join("Programs/omo/omo.exe"));
    }
    if candidates.iter().any(|p| p.is_file()) {
        return true;
    }
    home.join(".omo/binary-runtime").exists()
}

pub fn open_link(link: &str) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        let Some(loc) = installed_location() else {
            return Err("Friday Agents Chat is not installed.".to_owned());
        };
        let app_bundle = loc
            .executable
            .ancestors()
            .find(|p| p.extension().is_some_and(|e| e == "app"))
            .unwrap_or(&loc.executable);
        let status = std::process::Command::new("/usr/bin/open")
            .arg("-a")
            .arg(app_bundle)
            .arg(link)
            .status()
            .map_err(|e| format!("Could not open the thread: {e}"))?;
        if status.success() {
            Ok(())
        } else {
            Err(format!("Could not open the thread (status {status})."))
        }
    }
    #[cfg(target_os = "windows")]
    {
        if installed_location().is_none() {
            return Err("Friday Agents Chat is not installed.".to_owned());
        }
        let status = std::process::Command::new("cmd")
            .args(["/C", "start", "", link])
            .status()
            .map_err(|e| format!("Could not open the thread: {e}"))?;
        if status.success() {
            Ok(())
        } else {
            Err(format!("Could not open the thread (status {status})."))
        }
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        if installed_location().is_none() {
            return Err("Friday Agents Chat is not installed.".to_owned());
        }
        let status = std::process::Command::new("xdg-open")
            .arg(link)
            .status()
            .map_err(|e| format!("Could not open the thread: {e}"))?;
        if status.success() {
            Ok(())
        } else {
            Err(format!("Could not open the thread (status {status})."))
        }
    }
}

pub fn expand_tilde(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed
        .strip_prefix("~/")
        .or_else(|| trimmed.strip_prefix("~\\"))
        && let Some(home) = dirs::home_dir()
    {
        return home.join(rest);
    }
    if trimmed == "~"
        && let Some(home) = dirs::home_dir()
    {
        return home;
    }
    PathBuf::from(trimmed)
}

fn installed_candidates() -> Vec<AgentsLocation> {
    let mut out = Vec::new();
    #[cfg(target_os = "macos")]
    {
        for (bundle, exe) in [
            ("Friday Chat.app", "Friday Chat"),
            ("Friday Agents Chat.app", "Friday Agents Chat"),
        ] {
            let mut roots = vec![PathBuf::from("/Applications").join(bundle)];
            if let Some(home) = dirs::home_dir() {
                roots.push(home.join("Applications").join(bundle));
            }
            for app in roots {
                out.push(AgentsLocation {
                    executable: app.join("Contents/MacOS").join(exe),
                    bin_script: app.join("Contents/Resources/app.asar/apps/server/dist/bin.mjs"),
                    is_electron: true,
                });
            }
        }
    }
    #[cfg(target_os = "windows")]
    {
        for name in ["Friday Chat", "Friday Agents Chat"] {
            let mut roots = Vec::new();
            if let Some(local) = std::env::var_os("LOCALAPPDATA") {
                roots.push(PathBuf::from(local).join("Programs").join(name));
            }
            if let Some(pf) = std::env::var_os("ProgramFiles") {
                roots.push(PathBuf::from(pf).join(name));
            }
            for dir in roots {
                for asar in ["server.asar", "app.asar"] {
                    out.push(AgentsLocation {
                        executable: dir.join(format!("{name}.exe")),
                        bin_script: dir
                            .join("resources")
                            .join(asar)
                            .join("apps/server/dist/bin.mjs"),
                        is_electron: true,
                    });
                }
            }
        }
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        for (opt_name, exe) in [
            ("Friday Chat", "friday-chat"),
            ("Friday Agents Chat", "friday-agents-chat"),
        ] {
            let mut roots = Vec::new();
            if let Some(home) = dirs::home_dir() {
                roots.push(home.join(".local/lib/friday-agents"));
                roots.push(home.join(".local/share/friday-agents"));
            }
            roots.push(PathBuf::from("/opt").join(opt_name));
            for dir in roots {
                out.push(AgentsLocation {
                    executable: dir.join(exe),
                    bin_script: dir.join("resources/app.asar/apps/server/dist/bin.mjs"),
                    is_electron: true,
                });
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::bin_script_available;

    #[test]
    fn bin_script_available_recognizes_asar_archives() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let asar = dir.path().join("resources/server.asar");
        let parent = asar.parent().ok_or("missing parent")?;
        std::fs::create_dir_all(parent)?;
        let bin = asar.join("apps/server/dist/bin.mjs");
        assert!(!bin_script_available(&bin));
        std::fs::write(&asar, b"asar")?;
        assert!(bin_script_available(&bin));
        Ok(())
    }
}
