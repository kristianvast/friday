use std::collections::BTreeMap;

use friday_core::plugins::{
    Listing, PlatformDownload, PluginError, TargetPlatform, parse_index, sha256_hex, verify_sha256,
};

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn sample_listing(id: &str, tools: Vec<&str>) -> Listing {
    Listing {
        id: id.to_owned(),
        name: "Sample".to_owned(),
        author: "Friday".to_owned(),
        summary: "Test listing".to_owned(),
        version: "1.0.0".to_owned(),
        url: "https://example.invalid/sample.dylib".to_owned(),
        sha256: "a".repeat(64),
        tools: tools.into_iter().map(str::to_owned).collect(),
        instructions: Some("Use sample_run.".to_owned()),
        tick: Some(true),
        source: None,
        app: None,
        uses: Some(vec!["model".to_owned()]),
        plugin: None,
        plugin_sha256: None,
        downloads: None,
        plugin_downloads: None,
    }
}

#[test]
fn index_parses_mac_format_and_per_system_downloads() -> TestResult {
    let mac_json = br#"{
        "extensions": [{
            "id": "computer-use",
            "name": "Computer Use",
            "author": "Kristian Vastveit",
            "summary": "Drives screen.",
            "version": "1.0.0",
            "tools": ["computer_use_drive"],
            "uses": ["screen", "input", "model", "voice"],
            "url": "https://example.invalid/computer-use.dylib",
            "sha256": "82695dd9c14a7e878461bdd7c531594db4b48a4aa3fa762c651e9659ede50382"
        }]
    }"#;
    let parsed = parse_index(mac_json)?;
    assert_eq!(parsed.extensions.len(), 1);
    let listing = parsed.extensions.first().ok_or("missing listing")?;
    let mac_dl = listing.resolve_download(TargetPlatform::MacosArm64)?;
    assert_eq!(mac_dl.url, "https://example.invalid/computer-use.dylib");
    assert!(matches!(
        listing.resolve_download(TargetPlatform::LinuxX86_64),
        Err(PluginError::UnsupportedPlatform { .. })
    ));
    assert!(matches!(
        listing.resolve_download(TargetPlatform::WindowsX86_64),
        Err(PluginError::UnsupportedPlatform { .. })
    ));

    let multi_json = br#"{
        "extensions": [{
            "id": "echo",
            "name": "Echo",
            "author": "Friday",
            "summary": "Multi-platform",
            "version": "1.0.0",
            "tools": ["echo_say"],
            "url": "https://example.invalid/echo-mac.dylib",
            "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "downloads": {
                "macos-arm64": {
                    "url": "https://example.invalid/echo-macos-arm64.dylib",
                    "sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
                },
                "linux-x86_64": {
                    "url": "https://example.invalid/echo-linux-x86_64.so",
                    "sha256": "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
                },
                "windows-x86_64": {
                    "url": "https://example.invalid/echo-windows-x86_64.dll",
                    "sha256": "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
                }
            }
        }]
    }"#;
    let multi = parse_index(multi_json)?;
    let entry = multi.extensions.first().ok_or("missing entry")?;
    assert_eq!(
        entry.resolve_download(TargetPlatform::LinuxX86_64)?.url,
        "https://example.invalid/echo-linux-x86_64.so"
    );
    assert_eq!(
        entry.resolve_download(TargetPlatform::WindowsX86_64)?.url,
        "https://example.invalid/echo-windows-x86_64.dll"
    );
    assert!(matches!(
        entry.resolve_download(TargetPlatform::LinuxArm64),
        Err(PluginError::UnsupportedPlatform { .. })
    ));
    Ok(())
}

#[test]
fn app_listing_resolves_plugin_downloads_per_platform() -> TestResult {
    let mut listing = sample_listing("friday-agents", vec!["friday_agents_tasks"]);
    listing.app = Some("Friday Chat.app".to_owned());
    listing.plugin = Some("https://example.invalid/fa-mac.dylib".to_owned());
    listing.plugin_sha256 = Some("1".repeat(64));
    assert_eq!(
        listing
            .resolve_plugin_download(TargetPlatform::MacosArm64)?
            .ok_or("expected mac plugin")?
            .url,
        "https://example.invalid/fa-mac.dylib"
    );
    assert!(matches!(
        listing.resolve_plugin_download(TargetPlatform::WindowsX86_64),
        Err(PluginError::UnsupportedPlatform { .. })
    ));

    listing.plugin_downloads = Some(BTreeMap::from([(
        "windows-x86_64".to_owned(),
        PlatformDownload {
            url: "https://example.invalid/fa-win.dll".to_owned(),
            sha256: "2".repeat(64),
            sig_url: None,
        },
    )]));
    assert_eq!(
        listing
            .resolve_plugin_download(TargetPlatform::WindowsX86_64)?
            .ok_or("expected win plugin")?
            .url,
        "https://example.invalid/fa-win.dll"
    );
    Ok(())
}

#[test]
fn sha256_verification_accepts_match_and_rejects_mismatch() -> TestResult {
    let data = b"friday-extension-binary";
    let digest = sha256_hex(data);
    assert_eq!(digest.len(), 64);
    verify_sha256(data, &digest)?;
    verify_sha256(data, &digest.to_ascii_uppercase())?;
    assert!(matches!(
        verify_sha256(data, &"0".repeat(64)),
        Err(PluginError::ChecksumMismatch)
    ));
    assert!(matches!(
        verify_sha256(data, "short"),
        Err(PluginError::ChecksumMismatch)
    ));
    Ok(())
}
