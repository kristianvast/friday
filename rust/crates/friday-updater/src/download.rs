use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};

use scopeguard::guard;
use sha2::{Digest, Sha256};

use crate::error::UpdaterError;
use crate::http::{fetch_bounded, send_get};
use crate::key::{ED25519_SIGNATURE_LEN, ReleasePublicKey};
use crate::manifest::VerifiedRelease;

pub const MAX_MANIFEST_BYTES: u64 = 256 * 1024;
pub const MAX_SIGNATURE_BYTES: u64 = 1024;
pub const DEFAULT_MAX_DOWNLOAD_BYTES: u64 = 256 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DownloadProgress {
    pub downloaded: u64,
    pub total: u64,
}

impl DownloadProgress {
    pub fn fraction(self) -> f64 {
        if self.total == 0 {
            return 0.0;
        }
        #[expect(
            clippy::cast_precision_loss,
            reason = "progress ratio is for UI display only"
        )]
        let ratio = (self.downloaded as f64) / (self.total as f64);
        ratio.clamp(0.0, 1.0)
    }
}

#[derive(Debug)]
pub struct VerifiedDownload {
    release: VerifiedRelease,
    staged_path: PathBuf,
}

impl VerifiedDownload {
    pub(crate) const fn from_parts(release: VerifiedRelease, staged_path: PathBuf) -> Self {
        Self {
            release,
            staged_path,
        }
    }

    pub fn release(&self) -> &VerifiedRelease {
        &self.release
    }

    pub fn staged_path(&self) -> &Path {
        &self.staged_path
    }
}

pub async fn download_and_verify<F>(
    client: &reqwest::Client,
    release: VerifiedRelease,
    public_key: &ReleasePublicKey,
    staging_dir: &Path,
    max_download_bytes: u64,
    on_progress: F,
) -> Result<VerifiedDownload, UpdaterError>
where
    F: FnMut(DownloadProgress),
{
    if release.size > max_download_bytes {
        return Err(UpdaterError::OversizedDownload {
            actual: release.size,
            limit: max_download_bytes,
        });
    }
    fs::create_dir_all(staging_dir).map_err(|source| UpdaterError::Io {
        path: staging_dir.to_path_buf(),
        source,
    })?;

    let part_path = staging_dir.join(format!("{}.part", release.filename));
    let final_path = staging_dir.join(&release.filename);
    let cleanup = guard((part_path.clone(), final_path.clone()), |(part, dest)| {
        let _rm_part = fs::remove_file(part);
        let _rm_dest = fs::remove_file(dest);
    });

    let mut response = send_get(client, &release.url).await?;
    if let Some(declared) = response.content_length() {
        if declared > max_download_bytes {
            return Err(UpdaterError::OversizedDownload {
                actual: declared,
                limit: max_download_bytes,
            });
        }
        if declared != release.size {
            return Err(UpdaterError::SizeMismatch {
                expected: release.size,
                actual: declared,
            });
        }
    }

    let mut file = File::create(&part_path).map_err(|source| UpdaterError::Io {
        path: part_path.clone(),
        source,
    })?;
    // AUDIT F5: the staged download is replaced by the app bundle; owner-only.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let _ = file.set_permissions(std::fs::Permissions::from_mode(0o600));
    }
    let actual_sha256 = stream_and_hash(
        &mut response,
        &mut file,
        &part_path,
        &release,
        max_download_bytes,
        on_progress,
    )
    .await?;

    if actual_sha256 != release.sha256 {
        return Err(UpdaterError::HashMismatch {
            expected: release.sha256.clone(),
            actual: actual_sha256,
        });
    }

    let sig_bytes = fetch_bounded(client, &release.sig_url, MAX_SIGNATURE_BYTES).await?;
    if sig_bytes.len() != ED25519_SIGNATURE_LEN {
        return Err(UpdaterError::InvalidArtifactSignature(format!(
            "expected {ED25519_SIGNATURE_LEN}-byte artifact signature, got {} bytes",
            sig_bytes.len()
        )));
    }
    let staged_bytes = fs::read(&part_path).map_err(|source| UpdaterError::Io {
        path: part_path.clone(),
        source,
    })?;
    public_key.verify_artifact(&staged_bytes, &sig_bytes)?;

    if final_path.exists() {
        fs::remove_file(&final_path).map_err(|source| UpdaterError::Io {
            path: final_path.clone(),
            source,
        })?;
    }
    fs::rename(&part_path, &final_path).map_err(|source| UpdaterError::Io {
        path: final_path.clone(),
        source,
    })?;
    let _defused = scopeguard::ScopeGuard::into_inner(cleanup);

    Ok(VerifiedDownload {
        release,
        staged_path: final_path,
    })
}

async fn stream_and_hash<F>(
    response: &mut reqwest::Response,
    file: &mut File,
    part_path: &Path,
    release: &VerifiedRelease,
    max_download_bytes: u64,
    mut on_progress: F,
) -> Result<String, UpdaterError>
where
    F: FnMut(DownloadProgress),
{
    let mut hasher = Sha256::new();
    let mut downloaded: u64 = 0;
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|err| UpdaterError::HttpRequest {
            url: release.url.to_string(),
            message: err.to_string(),
        })?
    {
        let chunk_len = u64::try_from(chunk.len()).unwrap_or(u64::MAX);
        downloaded = downloaded
            .checked_add(chunk_len)
            .ok_or(UpdaterError::OversizedDownload {
                actual: u64::MAX,
                limit: max_download_bytes,
            })?;
        if downloaded > max_download_bytes {
            return Err(UpdaterError::OversizedDownload {
                actual: downloaded,
                limit: max_download_bytes,
            });
        }
        if downloaded > release.size {
            return Err(UpdaterError::SizeMismatch {
                expected: release.size,
                actual: downloaded,
            });
        }
        file.write_all(&chunk).map_err(|source| UpdaterError::Io {
            path: part_path.to_path_buf(),
            source,
        })?;
        hasher.update(&chunk);
        on_progress(DownloadProgress {
            downloaded,
            total: release.size,
        });
    }
    file.sync_all().map_err(|source| UpdaterError::Io {
        path: part_path.to_path_buf(),
        source,
    })?;
    if downloaded != release.size {
        return Err(UpdaterError::SizeMismatch {
            expected: release.size,
            actual: downloaded,
        });
    }
    Ok(hex::encode(hasher.finalize()))
}
