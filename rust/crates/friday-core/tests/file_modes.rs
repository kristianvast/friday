//! F5 PoC (2026-12-17 security audit): default file modes of Friday's writers
//! under a normal umask 022, on a multi-user host.
//!
//! Secure expectation (what the fix must produce): every secret-bearing file
//! 0600 and the home root 0700. Pre-fix, writers with no explicit mode
//! (memory write_atomic, Logger, WavWriter) land at 0644 while the home root
//! is 0755, so any local user can read Friday's memory, activity log, and
//! meeting audio. ActivityStore is the control: it calls ensure_owner_only
//! and must already be 0600 pre-fix.
//!
//! Run under umask 022: (umask 022; cargo test -p friday-core --test file_modes -- --nocapture)

use std::os::unix::fs::MetadataExt;
use std::path::Path;

use friday_core::capture::store::ActivityStore;
use friday_core::home::FridayHome;
use friday_core::log::Logger;
use friday_core::memory::io::write_atomic;

fn mode(p: &Path) -> u32 {
    std::fs::metadata(p).unwrap().mode() & 0o777
}

#[test]
fn file_modes_under_umask_022() {
    let dir = std::env::temp_dir().join(format!("f5-poc-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();

    // 1. memory write_atomic (memory/io.rs:102) - no mode set anywhere.
    let mem = dir.join("memory").join("notes.md");
    write_atomic(&mem, "F5 canary - private memory content\n").unwrap();
    let mem_mode = mode(&mem);
    let mem_parent_mode = mode(&dir.join("memory"));

    // 2. Logger (log.rs:24) - bare OpenOptions create+append.
    let log = Logger::at_path(dir.join("friday.log"));
    drop(log);
    let log_mode = mode(&dir.join("friday.log"));

    // 3. Home root: resolve_with uses plain create_dir_all (home.rs:30).
    let home = FridayHome::resolve_with(Some(dir.join("home").to_str().unwrap()), None).unwrap();
    let home_root_mode = mode(home.path());

    // 4. Control: ActivityStore (capture/store.rs:64) calls ensure_owner_only.
    let store = ActivityStore::open(&home).unwrap();
    drop(store);
    let act_mode = mode(&home.join("activity.sqlite"));

    println!("--- F5 file modes under umask 022 ---");
    println!("  memory notes.md        : {:04o}", mem_mode);
    println!("  memory parent dir      : {:04o}", mem_parent_mode);
    println!("  friday.log             : {:04o}", log_mode);
    println!("  home root dir          : {:04o}", home_root_mode);
    println!("  activity.sqlite (ctrl) : {:04o}", act_mode);

    // Secure expectation: owner-only everywhere.
    assert_eq!(mem_mode, 0o600, "F5: memory file world-readable: {:04o}", mem_mode);
    assert_eq!(log_mode, 0o600, "F5: friday.log world-readable: {:04o}", log_mode);
    assert_eq!(home_root_mode, 0o700, "F5: home root world-readable dir: {:04o}", home_root_mode);
    // Control: already protected pre-fix; if this fails the harness/umask is wrong.
    assert_eq!(act_mode, 0o600, "control broken: activity.sqlite is {:04o}", act_mode);
}