pub mod app_archive;
mod atomic_swap;
pub mod download;
pub mod error;
pub mod http;
pub mod key;
pub mod linux_archive;
pub mod linux_install;
pub mod manifest;
pub mod platform;
pub mod selftest;
mod selftest_fixture;
mod selftest_mock;
mod selftest_refusals;
mod selftest_windows;
pub mod staged;
pub mod version;
pub mod windows_auth;
pub mod windows_install;

use std::path::Path;

use serde::{Deserialize, Serialize};
use url::Url;

pub use app_archive::{DEFAULT_MAX_APP_UNPACKED_BYTES, unpack_app_tarball_safely};
pub use download::{
    DEFAULT_MAX_DOWNLOAD_BYTES, DownloadProgress, VerifiedDownload, download_and_verify,
};
pub use error::UpdaterError;
pub use http::build_http_client;
pub use key::ReleasePublicKey;
pub use linux_archive::{render_desktop_entry, spawn_linux_relaunch};
pub use linux_install::{
    DEFAULT_MAX_UNPACKED_BYTES, LinuxInstallOptions, LinuxInstallReport, LinuxInstallRoots,
    install_linux_atomic,
};
pub use manifest::{ArtifactEntry, ReleaseManifest, VerifiedManifest, VerifiedRelease};
pub use platform::{Arch, TargetOs, TargetPlatform, validate_base_url};
pub use staged::{
    clear_staged_metadata, clear_staged_release, load_staged_release, write_staged_release,
};
pub use version::{CurrentBuild, SemanticVersion, UpdateRelation, compare_release};
pub use windows_auth::{
    AuthenticodeVerifier, EXPECTED_WINDOWS_SIGNER, SystemAuthenticodeVerifier,
    verify_windows_authenticode,
};
pub use windows_install::{
    DeferredWindowsInstallOptions, VerifiedWindowsSetup, build_deferred_setup_command,
    schedule_deferred_windows_setup, verify_windows_setup,
};

pub const DEFAULT_RELEASE_BASE_URL: &str = "https://friday.vastveit.dev";
pub const OUTDATED_FOR_CLOUD: &str =
    "Friday needs an update to keep using Friday Cloud. Updating now.";

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum UpdatePhase {
    Idle,
    Checking,
    Downloading { downloaded: u64, total: u64 },
    Verifying,
    Installing,
    ReadyToRestart { version: String },
    Error { message: String },
}

impl UpdatePhase {
    pub const fn is_busy(&self) -> bool {
        matches!(
            self,
            Self::Checking | Self::Downloading { .. } | Self::Verifying | Self::Installing
        )
    }

    pub fn menu_title(&self, available: Option<&VerifiedRelease>) -> String {
        match self {
            Self::Downloading { downloaded, total } => {
                let pct = DownloadProgress {
                    downloaded: *downloaded,
                    total: *total,
                }
                .fraction()
                    * 100.0;
                #[expect(
                    clippy::cast_possible_truncation,
                    clippy::cast_sign_loss,
                    reason = "clamped to 0..=100"
                )]
                let rounded = pct.clamp(0.0, 100.0).round() as u8;
                format!("Downloading Update ({rounded}%)…")
            }
            Self::Verifying => "Verifying Update…".to_owned(),
            Self::Installing => "Installing Update…".to_owned(),
            Self::ReadyToRestart { version } => format!("Restart to Finish Update ({version})…"),
            Self::Idle | Self::Checking | Self::Error { .. } => match available {
                Some(release) if release.build > 0 => {
                    format!(
                        "Update Available ({} · #{})…",
                        release.version, release.build
                    )
                }
                Some(release) => format!("Update Available ({})…", release.version),
                None => "Check for Updates…".to_owned(),
            },
        }
    }
}

pub fn nudge_message(release: &VerifiedRelease) -> String {
    if release.build > 0 {
        format!(
            "Friday {} (build {}) is available. [View update](friday://updates)",
            release.version, release.build
        )
    } else {
        format!(
            "Friday {} is available. [View update](friday://updates)",
            release.version
        )
    }
}

#[derive(Debug, Clone)]
pub struct UpdaterConfig {
    pub base_url: Url,
    pub platform: TargetPlatform,
    pub public_key: ReleasePublicKey,
    pub max_download_bytes: u64,
    pub max_unpacked_bytes: u64,
    pub expected_windows_signer: String,
}

impl UpdaterConfig {
    pub fn with_embedded_key(base_url: Option<&str>) -> Result<Self, UpdaterError> {
        let public_key = ReleasePublicKey::embedded()?;
        Self::new(base_url, TargetPlatform::current(), public_key)
    }

    pub fn new(
        base_url: Option<&str>,
        platform: TargetPlatform,
        public_key: ReleasePublicKey,
    ) -> Result<Self, UpdaterError> {
        let base = validate_base_url(base_url.unwrap_or(DEFAULT_RELEASE_BASE_URL))?;
        Ok(Self {
            base_url: base,
            platform,
            public_key,
            max_download_bytes: DEFAULT_MAX_DOWNLOAD_BYTES,
            max_unpacked_bytes: DEFAULT_MAX_UNPACKED_BYTES,
            expected_windows_signer: EXPECTED_WINDOWS_SIGNER.to_owned(),
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CheckOutcome {
    UpdateAvailable(Box<VerifiedRelease>),
    UpToDate { current: String, latest: String },
    Downgrade { current: String, latest: String },
}

#[derive(Debug, Clone)]
pub struct Updater {
    config: UpdaterConfig,
    client: reqwest::Client,
}

impl Updater {
    pub fn new(config: UpdaterConfig) -> Result<Self, UpdaterError> {
        let client = build_http_client()?;
        Ok(Self { config, client })
    }

    pub fn config(&self) -> &UpdaterConfig {
        &self.config
    }

    pub async fn fetch_verified_manifest(&self) -> Result<VerifiedManifest, UpdaterError> {
        let manifest_url = self.config.platform.manifest_url(&self.config.base_url)?;
        let sig_url = self
            .config
            .platform
            .manifest_sig_url(&self.config.base_url)?;
        let manifest_bytes =
            http::fetch_bounded(&self.client, &manifest_url, download::MAX_MANIFEST_BYTES).await?;
        let sig_bytes =
            http::fetch_bounded(&self.client, &sig_url, download::MAX_SIGNATURE_BYTES).await?;
        VerifiedManifest::verify_and_parse(
            &manifest_bytes,
            &sig_bytes,
            &self.config.public_key,
            self.config.platform.os,
        )
    }

    pub async fn check(&self, current: &CurrentBuild) -> Result<CheckOutcome, UpdaterError> {
        let verified = self.fetch_verified_manifest().await?;
        match verified.relation_to(current) {
            UpdateRelation::Newer => {
                let release = verified.into_upgrade(
                    current,
                    self.config.platform,
                    &self.config.base_url,
                    self.config.max_download_bytes,
                )?;
                Ok(CheckOutcome::UpdateAvailable(Box::new(release)))
            }
            UpdateRelation::UpToDate => Ok(CheckOutcome::UpToDate {
                current: current.display_version(),
                latest: verified.display_version(),
            }),
            UpdateRelation::Downgrade => Ok(CheckOutcome::Downgrade {
                current: current.display_version(),
                latest: verified.display_version(),
            }),
        }
    }

    pub async fn require_upgrade(
        &self,
        current: &CurrentBuild,
    ) -> Result<VerifiedRelease, UpdaterError> {
        let verified = self.fetch_verified_manifest().await?;
        verified.into_upgrade(
            current,
            self.config.platform,
            &self.config.base_url,
            self.config.max_download_bytes,
        )
    }

    pub async fn download_verified<F>(
        &self,
        release: VerifiedRelease,
        staging_dir: &Path,
        on_progress: F,
    ) -> Result<VerifiedDownload, UpdaterError>
    where
        F: FnMut(DownloadProgress),
    {
        download_and_verify(
            &self.client,
            release,
            &self.config.public_key,
            staging_dir,
            self.config.max_download_bytes,
            on_progress,
        )
        .await
    }
}
