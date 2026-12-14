use std::fs;
use std::path::{Path, PathBuf};

use crate::download::VerifiedDownload;
use crate::error::UpdaterError;
use crate::platform::TargetOs;
use crate::windows_auth::AuthenticodeVerifier;

#[derive(Debug, Clone)]
pub struct VerifiedWindowsSetup {
    version: String,
    setup_path: PathBuf,
    signer: String,
}

impl VerifiedWindowsSetup {
    pub fn version(&self) -> &str {
        &self.version
    }

    pub fn setup_path(&self) -> &Path {
        &self.setup_path
    }

    pub fn signer(&self) -> &str {
        &self.signer
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DeferredWindowsInstallOptions {
    pub wait_pid: u32,
    pub launch_after_install: bool,
    pub cleanup_after_run: bool,
}

impl DeferredWindowsInstallOptions {
    pub fn for_current_process(launch_after_install: bool) -> Self {
        Self {
            wait_pid: std::process::id(),
            launch_after_install,
            cleanup_after_run: true,
        }
    }
}

pub fn verify_windows_setup(
    download: &VerifiedDownload,
    verifier: &dyn AuthenticodeVerifier,
    expected_signer: &str,
) -> Result<VerifiedWindowsSetup, UpdaterError> {
    if download.release().platform.os != TargetOs::Windows {
        return Err(UpdaterError::InstallFailed {
            path: download.staged_path().to_path_buf(),
            message: format!(
                "refusing non-Windows release '{}' for Windows setup",
                download.release().platform
            ),
        });
    }
    let signer = match verifier.verify_signer(download.staged_path(), expected_signer) {
        Ok(signer) => signer,
        Err(err) => {
            let _removed = fs::remove_file(download.staged_path());
            return Err(err);
        }
    };
    Ok(VerifiedWindowsSetup {
        version: download.release().version.to_string(),
        setup_path: download.staged_path().to_path_buf(),
        signer,
    })
}

pub fn build_deferred_setup_command(
    setup_path: &Path,
    options: DeferredWindowsInstallOptions,
) -> Result<String, UpdaterError> {
    let raw_path = setup_path.to_string_lossy();
    if raw_path.chars().any(char::is_control) {
        return Err(UpdaterError::InstallFailed {
            path: setup_path.to_path_buf(),
            message: "setup path contains control characters".to_owned(),
        });
    }
    let escaped = raw_path.replace('\'', "''");
    let args = if options.launch_after_install {
        "'/S','/launch'"
    } else {
        "'/S','/no-launch'"
    };
    let cleanup = if options.cleanup_after_run {
        format!("; Remove-Item -LiteralPath '{escaped}' -Force -ErrorAction SilentlyContinue")
    } else {
        String::new()
    };
    Ok(format!(
        "try {{ Wait-Process -Id {} -Timeout 60 -ErrorAction SilentlyContinue }} catch {{}}; \
         Start-Process -FilePath '{escaped}' -ArgumentList @({args}) -Wait{cleanup}",
        options.wait_pid
    ))
}

#[cfg(windows)]
pub(crate) fn spawn_deferred_powershell(script: &str) -> std::io::Result<std::process::Child> {
    use std::os::windows::process::CommandExt;
    use std::process::{Command, Stdio};
    use windows::Win32::System::Threading::{CREATE_NEW_PROCESS_GROUP, CREATE_NO_WINDOW};

    // CREATE_NO_WINDOW and DETACHED_PROCESS are mutually exclusive in Win32; passing
    // DETACHED_PROCESS causes Windows PowerShell 5.1 to exit immediately (code 0) without
    // executing `-Command`. CREATE_NO_WINDOW keeps the window hidden while still giving
    // PowerShell a hidden console host, and CREATE_NEW_PROCESS_GROUP detaches it from
    // Friday's process group so it survives Friday exiting.
    Command::new("powershell")
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-Command",
            script,
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags((CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP).0)
        .spawn()
}

#[cfg(windows)]
pub fn schedule_deferred_windows_setup(
    setup: &VerifiedWindowsSetup,
    options: DeferredWindowsInstallOptions,
) -> Result<(), UpdaterError> {
    let script = build_deferred_setup_command(setup.setup_path(), options)?;
    let _child = spawn_deferred_powershell(&script).map_err(|source| UpdaterError::Io {
        path: setup.setup_path().to_path_buf(),
        source,
    })?;
    Ok(())
}

#[cfg(not(windows))]
pub fn schedule_deferred_windows_setup(
    setup: &VerifiedWindowsSetup,
    _options: DeferredWindowsInstallOptions,
) -> Result<(), UpdaterError> {
    Err(UpdaterError::InstallFailed {
        path: setup.setup_path().to_path_buf(),
        message: "deferred Windows setup execution is only supported on Windows".to_owned(),
    })
}
