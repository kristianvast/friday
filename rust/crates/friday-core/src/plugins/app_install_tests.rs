use std::collections::BTreeMap;
use std::fs;
use std::path::Path;
use std::sync::Arc;

use friday_updater::{AuthenticodeVerifier, ReleasePublicKey, UpdaterError};
use ring::rand::SystemRandom;
use ring::signature::{Ed25519KeyPair, KeyPair as _};

use crate::home::FridayHome;
use crate::settings::Settings;

use super::app_paths::{AppInstallRoots, installed_app_version_with};
use super::clock::SystemClock;
use super::error::PluginError;
use super::index::{Listing, PlatformDownload, TargetPlatform, sha256_hex};
use super::manager::PluginManager;
use super::services::DefaultHostServices;

type TestResult = Result<(), Box<dyn std::error::Error>>;

struct RejectingAuth;
impl AuthenticodeVerifier for RejectingAuth {
    fn verify_signer(&self, _path: &Path, _expected: &str) -> Result<String, UpdaterError> {
        Err(UpdaterError::AuthenticodeInvalid("untrusted".to_owned()))
    }
}

fn make_tarball_bytes(stem: &str, exe_name: &str, content: &[u8]) -> Vec<u8> {
    let entry_path = format!("{stem}/{exe_name}");
    let mut header = [0u8; 512];
    for (i, b) in entry_path.bytes().enumerate() {
        if let Some(slot) = header.get_mut(i) {
            *slot = b;
        }
    }
    write_octal(&mut header, 100, 0o755, 8);
    write_octal(&mut header, 108, 0, 8);
    write_octal(&mut header, 116, 0, 8);
    write_octal(&mut header, 124, content.len() as u64, 12);
    write_octal(&mut header, 136, 0, 12);
    for slot in header.get_mut(148..156).into_iter().flatten() {
        *slot = b' ';
    }
    if let Some(slot) = header.get_mut(156) {
        *slot = b'0';
    }
    let cksum: u64 = header.iter().map(|&b| u64::from(b)).sum();
    write_octal(&mut header, 148, cksum, 7);
    let mut raw_tar = Vec::with_capacity(2048);
    raw_tar.extend_from_slice(&header);
    raw_tar.extend_from_slice(content);
    let padded_data = content.len().div_ceil(512) * 512;
    raw_tar.resize(512 + padded_data + 1024, 0);
    gzip_store(&raw_tar)
}

fn write_octal(buf: &mut [u8], offset: usize, value: u64, width: usize) {
    let formatted = format!("{value:0>w$o}\0", w = width.saturating_sub(1));
    for (i, b) in formatted.bytes().enumerate() {
        if let Some(slot) = buf.get_mut(offset + i) {
            *slot = b;
        }
    }
}

fn gzip_store(data: &[u8]) -> Vec<u8> {
    let mut out = vec![0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0, 0xff, 0x01];
    let len = u16::try_from(data.len()).unwrap_or(0);
    out.extend_from_slice(&len.to_le_bytes());
    out.extend_from_slice(&(!len).to_le_bytes());
    out.extend_from_slice(data);
    out.extend_from_slice(&crc32(data).to_le_bytes());
    out.extend_from_slice(&u32::try_from(data.len()).unwrap_or(0).to_le_bytes());
    out
}

fn crc32(bytes: &[u8]) -> u32 {
    let mut crc: u32 = 0xFFFF_FFFF;
    for &byte in bytes {
        crc ^= u32::from(byte);
        for _ in 0..8 {
            crc = if crc & 1 != 0 {
                (crc >> 1) ^ 0xEDB8_8320
            } else {
                crc >> 1
            };
        }
    }
    !crc
}

fn sample_listing(downloads: BTreeMap<String, PlatformDownload>) -> Listing {
    Listing {
        id: "friday-agents".to_owned(),
        name: "Friday Chat".to_owned(),
        author: "Kristian Vastveit".to_owned(),
        summary: "Coding agents".to_owned(),
        version: "0.1.16".to_owned(),
        url: "https://example.invalid/mac.zip".to_owned(),
        sha256: "a".repeat(64),
        tools: Vec::new(),
        instructions: None,
        tick: None,
        source: Some("https://github.com/kristianvast/friday-chat".to_owned()),
        app: Some("Friday Chat.app".to_owned()),
        uses: None,
        plugin: None,
        plugin_sha256: None,
        downloads: Some(downloads),
        plugin_downloads: None,
    }
}

#[tokio::test]
async fn linux_app_tarball_verifies_ed25519_and_installs_atomically() -> TestResult {
    let dir = tempfile::tempdir()?;
    let home = FridayHome::resolve_with(Some(dir.path().to_str().ok_or("utf8")?), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);

    let rng = SystemRandom::new();
    let pkcs8 = Ed25519KeyPair::generate_pkcs8(&rng).map_err(|e| e.to_string())?;
    let pair = Ed25519KeyPair::from_pkcs8(pkcs8.as_ref()).map_err(|e| e.to_string())?;
    let pub_bytes: [u8; 32] = pair
        .public_key()
        .as_ref()
        .try_into()
        .map_err(|_| "expected 32-byte pubkey")?;
    let release_key = ReleasePublicKey::from_bytes(pub_bytes);

    let tarball = make_tarball_bytes(
        "friday-chat-0.1.16-linux-x86_64",
        "friday-chat",
        b"#!/bin/sh\necho ok\n",
    );
    let sig = pair.sign(&tarball);
    let artifact_path = dir.path().join("friday-chat-0.1.16-linux-x86_64.tar.gz");
    let sig_path = dir
        .path()
        .join("friday-chat-0.1.16-linux-x86_64.tar.gz.sig");
    fs::write(&artifact_path, &tarball)?;
    fs::write(&sig_path, sig.as_ref())?;

    let artifact_url = url::Url::from_file_path(&artifact_path)
        .map_err(|()| "file url")?
        .to_string();
    let mut downloads = BTreeMap::new();
    downloads.insert(
        "linux-x86_64".to_owned(),
        PlatformDownload {
            url: artifact_url,
            sha256: sha256_hex(&tarball),
            sig_url: None,
        },
    );
    let listing = sample_listing(downloads);

    let fake_user_home = dir.path().join("user-home");
    fs::create_dir_all(&fake_user_home)?;
    let roots = AppInstallRoots {
        home_dir: Some(fake_user_home.clone()),
        local_app_data: None,
    };

    let manager = PluginManager::with_clock_and_target(
        home,
        settings,
        Arc::new(DefaultHostServices),
        Arc::new(SystemClock::new()),
        TargetPlatform::LinuxX86_64,
    )?
    .with_app_install_config(Some(release_key), Arc::new(RejectingAuth), roots.clone());

    assert_eq!(
        installed_app_version_with(&listing, TargetPlatform::LinuxX86_64, &roots),
        None
    );
    manager.install(&listing).await?;
    assert_eq!(
        installed_app_version_with(&listing, TargetPlatform::LinuxX86_64, &roots),
        Some("0.1.16".to_owned())
    );
    let installed_exe = fake_user_home.join(".local/lib/friday-agents/friday-chat");
    assert!(installed_exe.is_file());
    assert!(
        fake_user_home
            .join(".local/share/applications/friday-chat.desktop")
            .is_file()
    );

    fs::write(&sig_path, [0_u8; 64])?;
    let err = manager.install(&listing).await;
    assert!(matches!(err, Err(PluginError::SignatureInvalid(_))));
    assert!(installed_exe.is_file());
    Ok(())
}

#[tokio::test]
async fn windows_app_setup_refuses_untrusted_authenticode_signature() -> TestResult {
    let dir = tempfile::tempdir()?;
    let home = FridayHome::resolve_with(Some(dir.path().to_str().ok_or("utf8")?), None)?;
    let settings = Arc::new(Settings::load(&home, BTreeMap::new())?);

    let payload = b"MZfake-setup-exe";
    let setup_path = dir.path().join("Friday-Chat-0.1.16-x64.exe");
    fs::write(&setup_path, payload)?;
    let setup_url = url::Url::from_file_path(&setup_path)
        .map_err(|()| "file url")?
        .to_string();

    let mut downloads = BTreeMap::new();
    downloads.insert(
        "windows-x86_64".to_owned(),
        PlatformDownload {
            url: setup_url,
            sha256: sha256_hex(payload),
            sig_url: None,
        },
    );
    let listing = sample_listing(downloads);
    let roots = AppInstallRoots {
        home_dir: Some(dir.path().to_path_buf()),
        local_app_data: Some(dir.path().join("LocalAppData")),
    };

    let manager = PluginManager::with_clock_and_target(
        home,
        settings,
        Arc::new(DefaultHostServices),
        Arc::new(SystemClock::new()),
        TargetPlatform::WindowsX86_64,
    )?
    .with_app_install_config(None, Arc::new(RejectingAuth), roots);

    let err = manager.install(&listing).await;
    assert!(matches!(err, Err(PluginError::SignatureInvalid(_))));
    Ok(())
}

#[tokio::test]
async fn friday_chat_background_stage_waits_while_running_and_swaps_when_stopped() -> TestResult {
    let dir = tempfile::tempdir()?;
    let home = FridayHome::resolve_with(Some(dir.path().to_str().ok_or("utf8")?), None)?;

    let rng = SystemRandom::new();
    let pkcs8 = Ed25519KeyPair::generate_pkcs8(&rng).map_err(|e| e.to_string())?;
    let pair = Ed25519KeyPair::from_pkcs8(pkcs8.as_ref()).map_err(|e| e.to_string())?;
    let pub_bytes: [u8; 32] = pair
        .public_key()
        .as_ref()
        .try_into()
        .map_err(|_| "expected 32-byte pubkey")?;
    let release_key = ReleasePublicKey::from_bytes(pub_bytes);

    let fake_user_home = dir.path().join("user-home");
    fs::create_dir_all(&fake_user_home)?;
    let roots = AppInstallRoots {
        home_dir: Some(fake_user_home.clone()),
        local_app_data: None,
    };

    let build_listing =
        |version: &str, body: &[u8]| -> Result<Listing, Box<dyn std::error::Error>> {
            let tarball = make_tarball_bytes(
                &format!("friday-chat-{version}-linux-x86_64"),
                "friday-chat",
                body,
            );
            let sig = pair.sign(&tarball);
            let artifact = dir
                .path()
                .join(format!("friday-chat-{version}-linux-x86_64.tar.gz"));
            let sig_file = dir
                .path()
                .join(format!("friday-chat-{version}-linux-x86_64.tar.gz.sig"));
            fs::write(&artifact, &tarball)?;
            fs::write(&sig_file, sig.as_ref())?;
            let url = url::Url::from_file_path(&artifact)
                .map_err(|()| "file url")?
                .to_string();
            let mut downloads = BTreeMap::new();
            downloads.insert(
                "linux-x86_64".to_owned(),
                PlatformDownload {
                    url,
                    sha256: sha256_hex(&tarball),
                    sig_url: None,
                },
            );
            let mut listing = sample_listing(downloads);
            listing.version = version.to_owned();
            Ok(listing)
        };

    let v1 = build_listing("0.1.16", b"#!/bin/sh\necho v1\n")?;
    let v2 = build_listing("0.1.17", b"#!/bin/sh\necho v2\n")?;

    let index_path = dir.path().join("index.json");
    let index_url = url::Url::from_file_path(&index_path)
        .map_err(|()| "file url")?
        .to_string();
    fs::write(
        &index_path,
        serde_json::to_vec(&serde_json::json!({ "extensions": [v2.clone()] }))?,
    )?;
    let mut cli_overrides = BTreeMap::new();
    cli_overrides.insert("pluginIndexURL".to_owned(), index_url);
    let settings = Arc::new(Settings::load(&home, cli_overrides)?);

    let manager = PluginManager::with_clock_and_target(
        home,
        settings,
        Arc::new(DefaultHostServices),
        Arc::new(SystemClock::new()),
        TargetPlatform::LinuxX86_64,
    )?
    .with_app_install_config(Some(release_key), Arc::new(RejectingAuth), roots.clone());

    // Not installed yet -> background staging does nothing.
    manager.refresh_store().await?;
    assert!(!manager.stage_friday_chat_update().await?);
    assert!(!manager.has_staged_friday_chat());

    // Install v1, then stage v2 in the background.
    manager.install(&v1).await?;
    assert_eq!(
        installed_app_version_with(&v1, TargetPlatform::LinuxX86_64, &roots),
        Some("0.1.16".to_owned())
    );
    assert!(manager.stage_friday_chat_update().await?);
    assert!(manager.has_staged_friday_chat());
    // Staging again at the same version is a no-op.
    assert!(!manager.stage_friday_chat_update().await?);

    // While running, apply waits and preserves v1.
    assert!(!manager.apply_staged_friday_chat_if(true).await?);
    assert!(manager.has_staged_friday_chat());
    assert_eq!(
        installed_app_version_with(&v1, TargetPlatform::LinuxX86_64, &roots),
        Some("0.1.16".to_owned())
    );

    // Once stopped, apply swaps in v2 and clears pending.
    assert!(manager.apply_staged_friday_chat_if(false).await?);
    assert!(!manager.has_staged_friday_chat());
    assert_eq!(
        installed_app_version_with(&v2, TargetPlatform::LinuxX86_64, &roots),
        Some("0.1.17".to_owned())
    );
    let exe_body = fs::read_to_string(fake_user_home.join(".local/lib/friday-agents/friday-chat"))?;
    assert!(exe_body.contains("echo v2"));
    Ok(())
}
