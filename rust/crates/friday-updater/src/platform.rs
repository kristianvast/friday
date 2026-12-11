use std::fmt;

use serde::{Deserialize, Serialize};
use url::Url;

use crate::error::UpdaterError;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum TargetOs {
    Linux,
    Windows,
}

impl TargetOs {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Linux => "linux",
            Self::Windows => "windows",
        }
    }
}

impl fmt::Display for TargetOs {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Arch {
    #[serde(rename = "x86_64")]
    X86_64,
    #[serde(rename = "aarch64")]
    Aarch64,
}

impl Arch {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::X86_64 => "x86_64",
            Self::Aarch64 => "aarch64",
        }
    }

    pub const fn current() -> Self {
        #[cfg(target_arch = "aarch64")]
        {
            Self::Aarch64
        }
        #[cfg(not(target_arch = "aarch64"))]
        {
            Self::X86_64
        }
    }
}

impl fmt::Display for Arch {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct TargetPlatform {
    pub os: TargetOs,
    pub arch: Arch,
}

impl TargetPlatform {
    pub const fn new(os: TargetOs, arch: Arch) -> Self {
        Self { os, arch }
    }

    pub const fn current() -> Self {
        #[cfg(windows)]
        let os = TargetOs::Windows;
        #[cfg(not(windows))]
        let os = TargetOs::Linux;
        Self {
            os,
            arch: Arch::current(),
        }
    }

    pub fn release_dir_url(self, base_url: &Url) -> Result<Url, UpdaterError> {
        let mut base = base_url.clone();
        let trimmed = base.path().trim_end_matches('/');
        let path = format!("{trimmed}/releases/{}/", self.os.as_str());
        base.set_path(&path);
        base.set_query(None);
        base.set_fragment(None);
        Ok(base)
    }

    pub fn manifest_url(self, base_url: &Url) -> Result<Url, UpdaterError> {
        self.release_dir_url(base_url)?
            .join("latest.json")
            .map_err(|_| UpdaterError::InvalidUrl(base_url.to_string()))
    }

    pub fn manifest_sig_url(self, base_url: &Url) -> Result<Url, UpdaterError> {
        self.release_dir_url(base_url)?
            .join("latest.json.sig")
            .map_err(|_| UpdaterError::InvalidUrl(base_url.to_string()))
    }
}

impl fmt::Display for TargetPlatform {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}-{}", self.os, self.arch)
    }
}

pub fn validate_base_url(raw: &str) -> Result<Url, UpdaterError> {
    let trimmed = raw.trim();
    let parsed = Url::parse(trimmed).map_err(|_| UpdaterError::InvalidUrl(raw.to_owned()))?;
    if parsed.cannot_be_a_base() || !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(UpdaterError::InvalidUrl(raw.to_owned()));
    }
    if parsed.query().is_some() || parsed.fragment().is_some() {
        return Err(UpdaterError::InvalidUrl(raw.to_owned()));
    }
    let Some(host) = parsed.host_str().filter(|h| !h.is_empty()) else {
        return Err(UpdaterError::InvalidUrl(raw.to_owned()));
    };
    let allowed = match parsed.scheme() {
        "https" => true,
        "http" => matches!(host, "localhost" | "127.0.0.1" | "[::1]"),
        _ => false,
    };
    if !allowed {
        return Err(UpdaterError::InvalidUrl(raw.to_owned()));
    }
    Ok(parsed)
}
