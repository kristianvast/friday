use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

use chrono::Local;

use crate::home::FridayHome;

static GLOBAL_LOGGER: OnceLock<Logger> = OnceLock::new();

#[derive(Debug)]
pub struct Logger {
    path: PathBuf,
    file: Mutex<Option<File>>,
}

impl Logger {
    pub fn new(home: &FridayHome) -> Self {
        Self::at_path(home.join("friday.log"))
    }

    pub fn at_path(path: PathBuf) -> Self {
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .open(&path)
            .ok();
        // AUDIT F5: the log carries screen text and prompts; owner-only.
        #[cfg(unix)]
        if file.is_some() {
            use std::os::unix::fs::PermissionsExt as _;
            let _ = fs::set_permissions(&path, fs::Permissions::from_mode(0o600));
        }
        Self {
            path,
            file: Mutex::new(file),
        }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn format_line(text: &str) -> String {
        let stamp = Local::now().format("%H:%M:%S%.3f");
        format!("{stamp} {text}\n")
    }

    pub fn write(&self, text: &str) {
        let line = Self::format_line(text);
        let bytes = line.as_bytes();
        let mut guard = self
            .file
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let _stderr = std::io::stderr().write_all(bytes).ok();
        if let Some(file) = guard.as_mut() {
            let _file = file.write_all(bytes).ok();
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct Log;

impl Log {
    pub fn init(home: &FridayHome) {
        let _set = GLOBAL_LOGGER.set(Logger::new(home)).ok();
    }

    pub fn write(text: &str) {
        let logger = GLOBAL_LOGGER.get_or_init(|| match FridayHome::resolve() {
            Ok(home) => Logger::new(&home),
            Err(_) => Logger {
                path: PathBuf::new(),
                file: Mutex::new(None),
            },
        });
        logger.write(text);
    }
}
