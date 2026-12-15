use std::collections::BTreeMap;
use std::error::Error;
use std::path::Path;

use flate2::Compression;
use flate2::write::GzEncoder;
use friday_updater::linux_archive::{render_desktop_entry, unpack_tarball_safely};
use friday_updater::{
    Arch, ArtifactEntry, CurrentBuild, OUTDATED_FOR_CLOUD, ReleaseManifest, ReleasePublicKey,
    SemanticVersion, TargetOs, TargetPlatform, UpdatePhase, UpdateRelation, Updater, UpdaterConfig,
    UpdaterError, VerifiedManifest, clear_staged_release, compare_release, load_staged_release,
    validate_base_url, write_staged_release,
};
use ring::rand::SystemRandom;
use ring::signature::{Ed25519KeyPair, KeyPair};
use sha2::Digest as _;
use tar::{Builder, Header};
use url::Url;

type TestResult = Result<(), Box<dyn Error>>;

fn make_pair() -> Result<(Ed25519KeyPair, ReleasePublicKey), Box<dyn Error>> {
    let rng = SystemRandom::new();
    let pkcs8 = Ed25519KeyPair::generate_pkcs8(&rng).map_err(|_| "keygen failed")?;
    let pair = Ed25519KeyPair::from_pkcs8(pkcs8.as_ref()).map_err(|_| "parse pkcs8 failed")?;
    let bytes: [u8; 32] = pair
        .public_key()
        .as_ref()
        .try_into()
        .map_err(|_| "32-byte key expected")?;
    Ok((pair, ReleasePublicKey::from_bytes(bytes)))
}

#[test]
fn spki_pem_matches_install_sh_format_and_roundtrips() -> TestResult {
    let install_sh_pem = "-----BEGIN PUBLIC KEY-----\n\
MCowBQYDK2VwAyEAEEwGmuFo31Ro24+PVyCQzIMEgfp85j+GkVNGRPLDgQk=\n\
-----END PUBLIC KEY-----\n";
    let parsed = ReleasePublicKey::from_spki_pem(install_sh_pem)?;
    assert_eq!(parsed.to_spki_pem(), install_sh_pem);
    Ok(())
}

#[test]
fn version_comparison_handles_semver_builds_prerelease_and_unsafe_chars() -> TestResult {
    let cur = CurrentBuild::new("0.2.0", 100, "abc")?;
    assert_eq!(
        compare_release(&cur, &SemanticVersion::parse("0.2.0")?, 101),
        UpdateRelation::Newer
    );
    assert_eq!(
        compare_release(&cur, &SemanticVersion::parse("0.2.0")?, 100),
        UpdateRelation::UpToDate
    );
    assert_eq!(
        compare_release(&cur, &SemanticVersion::parse("0.2.0")?, 99),
        UpdateRelation::Downgrade
    );
    assert_eq!(
        compare_release(&cur, &SemanticVersion::parse("0.1.9")?, 999),
        UpdateRelation::Downgrade
    );
    assert_eq!(
        compare_release(&cur, &SemanticVersion::parse("0.2.0-rc.1")?, 500),
        UpdateRelation::Downgrade
    );
    let unnumbered = CurrentBuild::new("0.2.0", 0, "")?;
    assert_eq!(
        compare_release(&unnumbered, &SemanticVersion::parse("0.2.0")?, 771),
        UpdateRelation::UpToDate
    );
    assert_eq!(
        compare_release(&unnumbered, &SemanticVersion::parse("0.2.1")?, 1),
        UpdateRelation::Newer
    );
    assert!(SemanticVersion::parse("../0.2.0").is_err());
    assert!(SemanticVersion::parse(".0.2.0").is_err());
    assert!(SemanticVersion::parse("0.2.0;rm -rf /").is_err());
    Ok(())
}

#[test]
fn manifest_rejects_cross_os_off_origin_and_oversized_declared_artifact() -> TestResult {
    let (pair, pub_key) = make_pair()?;
    let base = validate_base_url("https://friday.vastveit.dev")?;
    let current = CurrentBuild::new("0.1.0", 1, "a")?;

    let mut artifacts = BTreeMap::new();
    artifacts.insert(
        "x86_64".to_owned(),
        ArtifactEntry {
            filename: "friday-0.2.0-linux-x86_64.tar.gz".to_owned(),
            url: "https://evil.example/releases/linux/friday-0.2.0-linux-x86_64.tar.gz".to_owned(),
            sha256: "a".repeat(64),
            size: 100,
        },
    );
    let manifest = ReleaseManifest {
        version: "0.2.0".to_owned(),
        build: 2,
        commit: String::new(),
        short_commit: String::new(),
        published_at: String::new(),
        notes: vec![],
        os: TargetOs::Linux,
        artifacts,
    };
    let raw = serde_json::to_vec(&manifest)?;
    let sig = pair.sign(&raw);

    let wrong_os =
        VerifiedManifest::verify_and_parse(&raw, sig.as_ref(), &pub_key, TargetOs::Windows);
    assert!(matches!(wrong_os, Err(UpdaterError::InvalidManifest(_))));

    let ok_manifest =
        VerifiedManifest::verify_and_parse(&raw, sig.as_ref(), &pub_key, TargetOs::Linux)?;
    let off_origin = ok_manifest.into_upgrade(
        &current,
        TargetPlatform::new(TargetOs::Linux, Arch::X86_64),
        &base,
        1024,
    );
    assert!(matches!(
        off_origin,
        Err(UpdaterError::RejectedArtifactUrl { .. })
    ));

    let mut big_artifacts = BTreeMap::new();
    big_artifacts.insert(
        "x86_64".to_owned(),
        ArtifactEntry {
            filename: "friday-0.2.0-linux-x86_64.tar.gz".to_owned(),
            url: "https://friday.vastveit.dev/releases/linux/friday-0.2.0-linux-x86_64.tar.gz"
                .to_owned(),
            sha256: "a".repeat(64),
            size: 4096,
        },
    );
    let big_manifest = ReleaseManifest {
        artifacts: big_artifacts,
        ..manifest
    };
    let big_raw = serde_json::to_vec(&big_manifest)?;
    let big_sig = pair.sign(&big_raw);
    let parsed_big =
        VerifiedManifest::verify_and_parse(&big_raw, big_sig.as_ref(), &pub_key, TargetOs::Linux)?;
    let oversized = parsed_big.into_upgrade(
        &current,
        TargetPlatform::new(TargetOs::Linux, Arch::X86_64),
        &base,
        1024,
    );
    assert!(matches!(
        oversized,
        Err(UpdaterError::OversizedDownload {
            actual: 4096,
            limit: 1024
        })
    ));
    Ok(())
}

#[test]
fn tar_unpacker_refuses_traversal_and_unpacked_size_bomb() -> TestResult {
    let dir = tempfile::tempdir()?;

    let traversal_tgz = dir.path().join("traversal.tar.gz");
    {
        let enc = GzEncoder::new(Vec::new(), Compression::default());
        let mut tar = Builder::new(enc);
        let mut h = Header::new_gnu();
        let data = b"escape";
        h.set_size(u64::try_from(data.len())?);
        h.set_mode(0o644);
        h.set_cksum();
        tar.append_data(&mut h, "other-root/bin/friday", &data[..])?;
        let bytes = tar.into_inner()?.finish()?;
        std::fs::write(&traversal_tgz, bytes)?;
    }
    let out = dir.path().join("out1");
    std::fs::create_dir_all(&out)?;
    assert!(matches!(
        unpack_tarball_safely(&traversal_tgz, &out, "friday-0.2.0-linux-x86_64", 4096),
        Err(UpdaterError::InvalidArchive(_))
    ));

    let bomb_tgz = dir.path().join("bomb.tar.gz");
    {
        let enc = GzEncoder::new(Vec::new(), Compression::default());
        let mut tar = Builder::new(enc);
        let mut h = Header::new_gnu();
        let data = vec![0_u8; 4096];
        h.set_size(u64::try_from(data.len())?);
        h.set_mode(0o644);
        h.set_cksum();
        tar.append_data(&mut h, "friday-0.2.0-linux-x86_64/bin/friday", &data[..])?;
        let bytes = tar.into_inner()?.finish()?;
        std::fs::write(&bomb_tgz, bytes)?;
    }
    let out2 = dir.path().join("out2");
    std::fs::create_dir_all(&out2)?;
    assert!(matches!(
        unpack_tarball_safely(&bomb_tgz, &out2, "friday-0.2.0-linux-x86_64", 1024),
        Err(UpdaterError::InvalidArchive(_))
    ));
    Ok(())
}

#[test]
fn desktop_entries_match_kwin_and_autostart_contracts() {
    let app = render_desktop_entry(Path::new("/home/u/.local/bin/friday"), false);
    assert!(app.contains("Exec=/home/u/.local/bin/friday %u"));
    assert!(app.contains("MimeType=x-scheme-handler/friday;"));
    assert!(app.contains("X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2"));
    assert!(app.contains("X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input"));

    let auto = render_desktop_entry(Path::new("/home/u/.local/bin/friday"), true);
    assert!(auto.contains("Exec=/home/u/.local/bin/friday\n"));
    assert!(auto.contains("X-GNOME-Autostart-enabled=true"));
    assert!(!auto.contains("X-KDE-DBUS-Restricted-Interfaces"));
}

#[test]
fn url_policy_refuses_plain_http_remote_and_allows_loopback() -> TestResult {
    assert!(validate_base_url("https://friday.vastveit.dev").is_ok());
    assert!(validate_base_url("http://127.0.0.1:8080").is_ok());
    assert!(validate_base_url("http://friday.vastveit.dev").is_err());
    assert!(validate_base_url("https://user@friday.vastveit.dev").is_err());
    let base = Url::parse("https://friday.vastveit.dev")?;
    let platform = TargetPlatform::new(TargetOs::Linux, Arch::X86_64);
    assert_eq!(
        platform.manifest_url(&base)?.as_str(),
        "https://friday.vastveit.dev/releases/linux/latest.json"
    );
    Ok(())
}

#[test]
fn phase_menu_titles_mirror_mac_updater_states() {
    assert_eq!(UpdatePhase::Idle.menu_title(None), "Check for Updates…");
    assert_eq!(
        UpdatePhase::Downloading {
            downloaded: 50,
            total: 100
        }
        .menu_title(None),
        "Downloading Update (50%)…"
    );
    assert_eq!(UpdatePhase::Verifying.menu_title(None), "Verifying Update…");
    assert_eq!(
        UpdatePhase::Installing.menu_title(None),
        "Installing Update…"
    );
}

#[test]
fn embedded_key_is_the_committed_release_key() -> Result<(), Box<dyn Error>> {
    let committed = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../installer/release-key.pub.pem"),
    )?;
    assert_eq!(
        ReleasePublicKey::embedded()?.to_spki_pem(),
        ReleasePublicKey::from_spki_pem(&committed)?.to_spki_pem()
    );
    Ok(())
}

#[tokio::test]
async fn staged_release_roundtrips_and_rejects_tampered_or_stale_artifacts() -> TestResult {
    let (pair, pub_key) = make_pair()?;
    let payload = b"fake-tarball-bytes-for-staging";
    let sha = hex::encode(sha2::Sha256::digest(payload));
    let payload_sig = pair.sign(payload);

    let dir = tempfile::tempdir()?;
    let pending = dir.path().join("pending");
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let base_url = format!("http://{addr}");

    let mut artifacts = BTreeMap::new();
    artifacts.insert(
        "x86_64".to_owned(),
        ArtifactEntry {
            filename: "friday-0.2.0-linux-x86_64.tar.gz".to_owned(),
            url: format!("{base_url}/releases/linux/friday-0.2.0-linux-x86_64.tar.gz"),
            sha256: sha,
            size: u64::try_from(payload.len())?,
        },
    );
    let manifest = ReleaseManifest {
        version: "0.2.0".to_owned(),
        build: 2,
        commit: "abc1234".to_owned(),
        short_commit: "abc1234".to_owned(),
        published_at: String::new(),
        notes: vec![],
        os: TargetOs::Linux,
        artifacts,
    };
    let manifest_bytes = serde_json::to_vec(&manifest)?;
    let manifest_sig = pair.sign(&manifest_bytes).as_ref().to_vec();
    let payload_vec = payload.to_vec();
    let payload_sig_vec = payload_sig.as_ref().to_vec();

    let server = tokio::spawn(async move {
        use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
        for _ in 0..4 {
            let Ok((mut stream, _)) = listener.accept().await else {
                break;
            };
            let mut req_buf = [0_u8; 1024];
            let n = stream.read(&mut req_buf).await.unwrap_or(0);
            let req = String::from_utf8_lossy(req_buf.get(..n).unwrap_or(&[]));
            let path = req.split_whitespace().nth(1).unwrap_or("");
            let body: &[u8] = if path.ends_with("latest.json") {
                &manifest_bytes
            } else if path.ends_with("latest.json.sig") {
                &manifest_sig
            } else if path.ends_with(".tar.gz.sig") {
                &payload_sig_vec
            } else {
                &payload_vec
            };
            let header = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                body.len()
            );
            if stream.write_all(header.as_bytes()).await.is_ok() {
                let _written = stream.write_all(body).await;
            }
        }
    });

    let config = UpdaterConfig::new(
        Some(&base_url),
        TargetPlatform::new(TargetOs::Linux, Arch::X86_64),
        pub_key,
    )?;
    let updater = Updater::new(config)?;
    let current = CurrentBuild::new("0.1.0", 1, "old")?;
    let release = updater.require_upgrade(&current).await?;
    let dl = updater.download_verified(release, &pending, |_| {}).await?;
    write_staged_release(&pending, &dl)?;
    server.abort();

    let loaded = load_staged_release(&pending, &current).ok_or("expected staged release")?;
    assert_eq!(loaded.release().version.as_str(), "0.2.0");
    assert_eq!(loaded.release().build, 2);

    // Already up-to-date build cleans up stale staging.
    let same = CurrentBuild::new("0.2.0", 2, "new")?;
    assert!(load_staged_release(&pending, &same).is_none());
    assert!(!pending.exists());

    // Tampered artifact file is refused and cleaned up.
    write_staged_release(&pending, &dl)?;
    std::fs::write(
        pending.join("friday-0.2.0-linux-x86_64.tar.gz"),
        b"tampered-bytes-of-same-length!",
    )?;
    assert!(load_staged_release(&pending, &current).is_none());
    clear_staged_release(&pending);
    assert_eq!(
        OUTDATED_FOR_CLOUD,
        "Friday needs an update to keep using Friday Cloud. Updating now."
    );
    Ok(())
}
