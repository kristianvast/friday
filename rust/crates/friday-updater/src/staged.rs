use std::fs::{self, File};
use std::io::Read as _;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest as _, Sha256};
use url::Url;

use crate::download::VerifiedDownload;
use crate::error::UpdaterError;
use crate::manifest::VerifiedRelease;
use crate::platform::TargetPlatform;
use crate::version::{CurrentBuild, SemanticVersion, UpdateRelation, compare_release};

const PENDING_META_FILE: &str = "pending.json";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct StagedReleaseMetadata {
    platform: TargetPlatform,
    version: String,
    build: u64,
    commit: String,
    notes: Vec<String>,
    filename: String,
    url: String,
    sig_url: String,
    sha256: String,
    size: u64,
}

impl StagedReleaseMetadata {
    fn from_release(release: &VerifiedRelease) -> Self {
        Self {
            platform: release.platform,
            version: release.version.as_str().to_owned(),
            build: release.build,
            commit: release.commit.clone(),
            notes: release.notes.clone(),
            filename: release.filename.clone(),
            url: release.url.to_string(),
            sig_url: release.sig_url.to_string(),
            sha256: release.sha256.clone(),
            size: release.size,
        }
    }

    fn into_release(self) -> Option<VerifiedRelease> {
        let version = SemanticVersion::parse(&self.version).ok()?;
        let url = Url::parse(&self.url).ok()?;
        let sig_url = Url::parse(&self.sig_url).ok()?;
        Some(VerifiedRelease {
            platform: self.platform,
            version,
            build: self.build,
            commit: self.commit,
            notes: self.notes,
            filename: self.filename,
            url,
            sig_url,
            sha256: self.sha256,
            size: self.size,
        })
    }
}

pub fn write_staged_release(
    pending_dir: &Path,
    download: &VerifiedDownload,
) -> Result<(), UpdaterError> {
    fs::create_dir_all(pending_dir).map_err(|source| UpdaterError::Io {
        path: pending_dir.to_path_buf(),
        source,
    })?;
    let meta = StagedReleaseMetadata::from_release(download.release());
    let json = serde_json::to_vec_pretty(&meta)
        .map_err(|err| UpdaterError::InvalidManifest(err.to_string()))?;
    let tmp_path = pending_dir.join(format!("{PENDING_META_FILE}.tmp"));
    let meta_path = pending_dir.join(PENDING_META_FILE);
    fs::write(&tmp_path, json).map_err(|source| UpdaterError::Io {
        path: tmp_path.clone(),
        source,
    })?;
    if meta_path.exists() {
        let _rm = fs::remove_file(&meta_path);
    }
    fs::rename(&tmp_path, &meta_path).map_err(|source| UpdaterError::Io {
        path: meta_path,
        source,
    })?;
    Ok(())
}

pub fn load_staged_release(pending_dir: &Path, current: &CurrentBuild) -> Option<VerifiedDownload> {
    let meta_path = pending_dir.join(PENDING_META_FILE);
    let bytes = fs::read(&meta_path).ok()?;
    let Ok(meta) = serde_json::from_slice::<StagedReleaseMetadata>(&bytes) else {
        clear_staged_release(pending_dir);
        return None;
    };
    let Some(release) = meta.into_release() else {
        clear_staged_release(pending_dir);
        return None;
    };
    if compare_release(current, &release.version, release.build) != UpdateRelation::Newer {
        clear_staged_release(pending_dir);
        return None;
    }
    let staged_path = safe_staged_file(pending_dir, &release.filename)?;
    if !verify_staged_file(&staged_path, release.size, &release.sha256) {
        clear_staged_release(pending_dir);
        return None;
    }
    Some(VerifiedDownload::from_parts(release, staged_path))
}

pub fn clear_staged_release(pending_dir: &Path) {
    let _rm = fs::remove_dir_all(pending_dir);
}

pub fn clear_staged_metadata(pending_dir: &Path) {
    let _rm = fs::remove_file(pending_dir.join(PENDING_META_FILE));
}

fn safe_staged_file(pending_dir: &Path, filename: &str) -> Option<PathBuf> {
    let name = Path::new(filename);
    if name.file_name().and_then(|s| s.to_str()) != Some(filename)
        || filename.is_empty()
        || filename == "."
        || filename == ".."
    {
        return None;
    }
    let path = pending_dir.join(filename);
    path.is_file().then_some(path)
}

fn verify_staged_file(path: &Path, expected_size: u64, expected_sha256: &str) -> bool {
    let Ok(meta) = fs::metadata(path) else {
        return false;
    };
    if meta.len() != expected_size {
        return false;
    }
    let Ok(mut file) = File::open(path) else {
        return false;
    };
    let mut hasher = Sha256::new();
    let mut buf = [0_u8; 16 * 1024];
    loop {
        match file.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => hasher.update(buf.get(..n).unwrap_or(&[])),
            Err(_) => return false,
        }
    }
    hex::encode(hasher.finalize()) == expected_sha256.to_ascii_lowercase()
}
