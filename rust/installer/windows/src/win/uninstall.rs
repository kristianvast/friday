use crate::win::{SetupError, current_layout, process, registry, shortcut};
use std::env;
use std::fs;
use std::io::ErrorKind;
use std::path::Path;

pub fn run_uninstall(purge_data: bool) -> Result<(), SetupError> {
    let layout = current_layout()?;
    let _ = process::close_running_friday()?;

    registry::remove_install_entries()?;
    shortcut::remove_shortcuts(&layout)?;

    remove_file_if_present(&layout.app_exe)?;
    remove_file_if_present(&layout.icon_file)?;

    let current = env::current_exe().ok();
    let running_from_install = current
        .as_deref()
        .is_some_and(|exe| same_path(exe, &layout.setup_exe));

    if running_from_install {
        process::schedule_self_cleanup(&layout.setup_exe, &layout.install_dir)?;
    } else {
        remove_file_if_present(&layout.setup_exe)?;
        if layout.install_dir.exists()
            && let Err(err) = fs::remove_dir_all(&layout.install_dir)
        {
            eprintln!("remove install dir: {err}");
        }
    }

    if purge_data && layout.data_dir.exists() {
        fs::remove_dir_all(&layout.data_dir)
            .map_err(|err| SetupError::Filesystem(format!("remove data dir: {err}")))?;
    }

    Ok(())
}

fn remove_file_if_present(path: &Path) -> Result<(), SetupError> {
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == ErrorKind::NotFound => Ok(()),
        Err(err) => Err(SetupError::Filesystem(format!(
            "remove {}: {err}",
            path.display()
        ))),
    }
}

fn same_path(a: &Path, b: &Path) -> bool {
    let ca = fs::canonicalize(a).unwrap_or_else(|_| a.to_path_buf());
    let cb = fs::canonicalize(b).unwrap_or_else(|_| b.to_path_buf());
    ca.to_string_lossy()
        .eq_ignore_ascii_case(&cb.to_string_lossy())
}
