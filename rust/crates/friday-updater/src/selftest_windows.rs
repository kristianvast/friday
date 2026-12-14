use std::path::Path;

use crate::error::UpdaterError;
use crate::platform::{Arch, TargetOs, TargetPlatform};
use crate::selftest::CaseOutcome;
use crate::selftest_fixture::{MockSigner, build_release_fixture, routes_from_fixture};
use crate::selftest_mock::MockServer;
use crate::version::CurrentBuild;
use crate::windows_auth::{EXPECTED_WINDOWS_SIGNER, SystemAuthenticodeVerifier};
use crate::windows_install::{
    DeferredWindowsInstallOptions, build_deferred_setup_command, verify_windows_setup,
};
use crate::{Updater, UpdaterConfig};

pub(crate) async fn check_windows_platform() -> CaseOutcome {
    let name = "Windows unsigned setup refusal and deferred silent setup";
    let Ok(signer) = MockSigner::generate() else {
        return CaseOutcome::fail(name, "key failed");
    };
    let Ok(pub_key) = signer.public_key() else {
        return CaseOutcome::fail(name, "pubkey failed");
    };
    let platform = TargetPlatform::new(TargetOs::Windows, Arch::current());
    let fake_exe = b"MZ\x90\x00unsigned-friday-setup-fixture".to_vec();
    let Ok(server) = MockServer::start_with(|base| {
        let fixture =
            build_release_fixture(base, platform, "0.2.0", 200, fake_exe, &signer, &signer)?;
        Ok(routes_from_fixture(platform.os, &fixture))
    })
    .await
    else {
        return CaseOutcome::fail(name, "server failed");
    };
    let Ok(scratch) = tempfile::tempdir() else {
        return CaseOutcome::fail(name, "tempdir failed");
    };
    let Ok(cfg) = UpdaterConfig::new(Some(server.base_url.as_str()), platform, pub_key) else {
        return CaseOutcome::fail(name, "config failed");
    };
    let Ok(updater) = Updater::new(cfg) else {
        return CaseOutcome::fail(name, "updater failed");
    };
    let Ok(current) = CurrentBuild::new("0.1.0", 100, "aaaa111") else {
        return CaseOutcome::fail(name, "build failed");
    };
    let Ok(release) = updater.require_upgrade(&current).await else {
        return CaseOutcome::fail(name, "Windows manifest failed");
    };
    let Ok(download) = updater
        .download_verified(release, &scratch.path().join("win-staging"), |_| {})
        .await
    else {
        return CaseOutcome::fail(name, "Windows download verification failed");
    };
    let staged_copy = download.staged_path().to_path_buf();
    let auth_res = verify_windows_setup(
        &download,
        &SystemAuthenticodeVerifier,
        EXPECTED_WINDOWS_SIGNER,
    );
    let Err(auth_err @ UpdaterError::AuthenticodeInvalid(_)) = auth_res else {
        return CaseOutcome::fail(
            name,
            format!("expected AuthenticodeInvalid, got {auth_res:?}"),
        );
    };
    if staged_copy.exists() {
        return CaseOutcome::fail(name, "unsigned staged exe was not deleted on refusal");
    }

    let Ok(cmd) = build_deferred_setup_command(
        Path::new(r"C:\Users\tester\AppData\Local\Friday\updates\FridaySetup.exe"),
        DeferredWindowsInstallOptions {
            wait_pid: 4242,
            launch_after_install: true,
            cleanup_after_run: true,
        },
    ) else {
        return CaseOutcome::fail(name, "deferred setup command failed");
    };
    if !cmd.contains("Wait-Process -Id 4242") || !cmd.contains("'/S','/launch'") {
        return CaseOutcome::fail(name, format!("unexpected deferred command: {cmd}"));
    }

    #[cfg(windows)]
    if let Err(err) = verify_windows_deferred_execution(scratch.path()) {
        return CaseOutcome::fail(name, err);
    }

    CaseOutcome::pass(name, format!("refused unsigned exe: {auth_err}"))
}

#[cfg(windows)]
fn verify_windows_deferred_execution(scratch: &Path) -> Result<(), String> {
    use std::fs;
    use std::process::{Command, Stdio};

    let marker = scratch.join("deferred-installed.txt");
    let stub = scratch.join("FridaySetupStub.cmd");
    let stub_body = format!("@echo off\r\necho %* > \"{}\"\r\n", marker.display());
    fs::write(&stub, stub_body).map_err(|e| format!("write stub: {e}"))?;

    let mut dummy = Command::new("cmd")
        .args(["/c", "exit", "0"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("spawn dummy pid: {e}"))?;
    let dummy_pid = dummy.id();
    let _waited = dummy.wait();

    let script = build_deferred_setup_command(
        &stub,
        DeferredWindowsInstallOptions {
            wait_pid: dummy_pid,
            launch_after_install: false,
            cleanup_after_run: false,
        },
    )
    .map_err(|e| format!("build script: {e}"))?;

    let mut child = crate::windows_install::spawn_deferred_powershell(&script)
        .map_err(|e| format!("run deferred powershell: {e}"))?;
    let status = child
        .wait()
        .map_err(|e| format!("wait deferred powershell: {e}"))?;
    if !status.success() {
        return Err(format!("deferred helper exited with {status}"));
    }
    let recorded = fs::read_to_string(&marker).map_err(|e| format!("read marker: {e}"))?;
    if !recorded.contains("/S") || !recorded.contains("/no-launch") {
        return Err(format!("stub did not receive silent args: '{recorded}'"));
    }
    Ok(())
}
