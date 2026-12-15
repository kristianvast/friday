use std::process::Command;

fn from_env() -> Option<String> {
    let raw = std::env::var("FRIDAY_BUILD_NUMBER").ok()?;
    let trimmed = raw.trim();
    assert!(
        trimmed.parse::<u64>().is_ok(),
        "FRIDAY_BUILD_NUMBER must be a whole number, got '{trimmed}'"
    );
    Some(trimmed.to_owned())
}

fn from_git() -> Option<String> {
    let dir = std::env::var("CARGO_MANIFEST_DIR").ok()?;
    let out = Command::new("git")
        .args(["-C", &dir, "rev-list", "--count", "HEAD"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let count = String::from_utf8(out.stdout).ok()?.trim().to_owned();
    count.parse::<u64>().ok().map(|_| count)
}

fn main() {
    println!("cargo:rerun-if-env-changed=FRIDAY_BUILD_NUMBER");
    println!("cargo:rerun-if-env-changed=FRIDAY_BUILD_CHANNEL");
    println!("cargo:rerun-if-changed=../../.git/HEAD");
    let channel = match std::env::var("FRIDAY_BUILD_CHANNEL").as_deref() {
        Ok("release") => "release",
        _ => "local",
    };
    let build = from_env().or_else(from_git).unwrap_or_else(|| {
        assert!(
            channel != "release",
            "release builds need FRIDAY_BUILD_NUMBER or a git checkout with full history"
        );
        "0".to_owned()
    });
    println!("cargo:rustc-env=FRIDAY_BUILD_NUMBER={build}");
    println!("cargo:rustc-env=FRIDAY_BUILD_CHANNEL={channel}");
    tauri_build::build();
}
