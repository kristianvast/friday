use std::fs;
use std::path::{Path, PathBuf};

use crate::env::Env;
use crate::error::CoreError;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FridayHome(PathBuf);

impl FridayHome {
    pub fn resolve() -> Result<Self, CoreError> {
        Self::resolve_with(Env::home().as_deref(), dirs::data_dir())
    }

    pub fn resolve_scratch() -> Result<Self, CoreError> {
        let Some(override_path) = Env::home() else {
            return Err(CoreError::MissingScratchHome);
        };
        Self::resolve_with(Some(&override_path), None)
    }

    pub fn resolve_with(
        env_override: Option<&str>,
        data_dir: Option<PathBuf>,
    ) -> Result<Self, CoreError> {
        let base = match env_override.filter(|s| !s.is_empty()) {
            Some(path) => PathBuf::from(path),
            None => data_dir.ok_or(CoreError::NoDataDir)?.join("Friday"),
        };
        fs::create_dir_all(&base).map_err(|source| CoreError::Io {
            path: base.clone(),
            source,
        })?;
        // AUDIT F5: the home root guards every file beneath it; keep it owner-only
        // (subdirectories stay 0755, but traversal stops at 0700 here).
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt as _;
            let _ = fs::set_permissions(&base, fs::Permissions::from_mode(0o700));
        }
        Ok(Self(base))
    }

    pub fn path(&self) -> &Path {
        &self.0
    }

    pub fn join(&self, relative: impl AsRef<Path>) -> PathBuf {
        self.0.join(relative)
    }
}
