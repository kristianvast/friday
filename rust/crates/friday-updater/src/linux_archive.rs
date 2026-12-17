use std::fs::{self, File};
use std::io::Read;
use std::path::{Component, Path};
use std::process::{Command, Stdio};

use flate2::read::GzDecoder;
use tar::Archive;

use crate::error::UpdaterError;

pub fn unpack_tarball_safely(
    tarball_path: &Path,
    dest_dir: &Path,
    expected_stem: &str,
    max_unpacked_bytes: u64,
) -> Result<(), UpdaterError> {
    let file = File::open(tarball_path).map_err(|source| UpdaterError::Io {
        path: tarball_path.to_path_buf(),
        source,
    })?;
    let mut archive = Archive::new(GzDecoder::new(file));
    let entries = archive
        .entries()
        .map_err(|err| UpdaterError::InvalidArchive(format!("read tar entries: {err}")))?;

    let mut total_unpacked: u64 = 0;
    for entry_result in entries {
        let mut entry = entry_result
            .map_err(|err| UpdaterError::InvalidArchive(format!("corrupt tar entry: {err}")))?;
        let entry_type = entry.header().entry_type();
        if !entry_type.is_file() && !entry_type.is_dir() {
            return Err(UpdaterError::InvalidArchive(format!(
                "refusing unsupported tar entry type {entry_type:?}"
            )));
        }
        let rel = entry
            .path()
            .map_err(|err| UpdaterError::InvalidArchive(format!("invalid tar path: {err}")))?
            .into_owned();
        validate_tar_path(&rel, expected_stem)?;

        let out_path = dest_dir.join(&rel);
        if entry_type.is_dir() {
            fs::create_dir_all(&out_path).map_err(|source| UpdaterError::Io {
                path: out_path,
                source,
            })?;
            continue;
        }
        if let Some(parent) = out_path.parent() {
            fs::create_dir_all(parent).map_err(|source| UpdaterError::Io {
                path: parent.to_path_buf(),
                source,
            })?;
        }
        let mut out = File::create(&out_path).map_err(|source| UpdaterError::Io {
            path: out_path.clone(),
            source,
        })?;
        // AUDIT F5: extracted files become executables; owner-only.
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt as _;
            let _ = out.set_permissions(std::fs::Permissions::from_mode(0o600));
        }
        let mut buf = [0_u8; 16 * 1024];
        loop {
            let n = entry
                .read(&mut buf)
                .map_err(|err| UpdaterError::InvalidArchive(format!("extract file: {err}")))?;
            if n == 0 {
                break;
            }
            let n_u64 = u64::try_from(n).unwrap_or(u64::MAX);
            total_unpacked = total_unpacked
                .checked_add(n_u64)
                .ok_or_else(|| UpdaterError::InvalidArchive("unpacked size overflow".to_owned()))?;
            if total_unpacked > max_unpacked_bytes {
                return Err(UpdaterError::InvalidArchive(format!(
                    "unpacked archive exceeds limit of {max_unpacked_bytes} bytes"
                )));
            }
            std::io::Write::write_all(&mut out, buf.get(..n).unwrap_or(&[])).map_err(|source| {
                UpdaterError::Io {
                    path: out_path.clone(),
                    source,
                }
            })?;
        }
    }
    Ok(())
}

pub fn validate_tar_path(rel: &Path, expected_stem: &str) -> Result<(), UpdaterError> {
    let mut components = rel.components();
    let Some(Component::Normal(first)) = components.next() else {
        return Err(UpdaterError::InvalidArchive(format!(
            "refusing archive path '{}'",
            rel.display()
        )));
    };
    if first != expected_stem {
        return Err(UpdaterError::InvalidArchive(format!(
            "archive entry '{}' is outside expected root '{expected_stem}'",
            rel.display()
        )));
    }
    for comp in components {
        if !matches!(comp, Component::Normal(_)) {
            return Err(UpdaterError::InvalidArchive(format!(
                "refusing traversal component in '{}'",
                rel.display()
            )));
        }
    }
    Ok(())
}

pub fn render_desktop_entry(bin_path: &Path, autostart: bool) -> String {
    let exec = bin_path.to_string_lossy();
    if autostart {
        format!(
            "[Desktop Entry]\n\
             Type=Application\n\
             Name=Friday\n\
             Comment=Voice and screen companion\n\
             Icon=friday\n\
             Terminal=false\n\
             Categories=Utility;\n\
             StartupNotify=false\n\
             Exec={exec}\n\
             X-GNOME-Autostart-enabled=true\n"
        )
    } else {
        format!(
            "[Desktop Entry]\n\
             Type=Application\n\
             Name=Friday\n\
             Comment=Voice and screen companion\n\
             Icon=friday\n\
             Terminal=false\n\
             Categories=Utility;\n\
             StartupNotify=false\n\
             Exec={exec} %u\n\
             MimeType=x-scheme-handler/friday;\n\
             X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2\n\
             X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input\n"
        )
    }
}

pub fn refresh_desktop_caches(data_home: &Path) {
    let apps = data_home.join("applications");
    let icons = data_home.join("icons").join("hicolor");
    let _db = Command::new("update-desktop-database")
        .arg(&apps)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    let _icons = Command::new("gtk-update-icon-cache")
        .args(["-f", "-t"])
        .arg(&icons)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    let _kde = Command::new("kbuildsycoca6")
        .arg("--noincremental")
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

pub fn spawn_linux_relaunch(bin_path: &Path, wait_pid: u32) -> Result<(), UpdaterError> {
    let script = format!(
        "n=0; while kill -0 {wait_pid} 2>/dev/null && [ $n -lt 100 ]; do n=$((n+1)); sleep 0.1; done; exec \"$1\""
    );
    let _child = Command::new("/bin/sh")
        .arg("-c")
        .arg(script)
        .arg("friday-update-relaunch")
        .arg(bin_path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|source| UpdaterError::Io {
            path: bin_path.to_path_buf(),
            source,
        })?;
    Ok(())
}
