use std::cmp::Ordering;
use std::fmt;

use crate::error::UpdaterError;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SemanticVersion {
    raw: String,
    major: u64,
    minor: u64,
    patch: u64,
    revision: u64,
    prerelease: Option<String>,
}

impl SemanticVersion {
    pub fn parse(raw: &str) -> Result<Self, UpdaterError> {
        let trimmed = raw.trim();
        validate_safe_version_chars(trimmed)?;
        let stripped = trimmed.strip_prefix('v').unwrap_or(trimmed);
        let without_meta = stripped.split('+').next().unwrap_or(stripped);
        let (core, prerelease) = match without_meta.split_once('-') {
            Some((left, right)) if !right.is_empty() => (left, Some(right.to_owned())),
            Some(_) => return Err(UpdaterError::InvalidVersion(raw.to_owned())),
            None => (without_meta, None),
        };
        let mut parts = core.split('.');
        let major = parse_component(parts.next(), raw)?;
        let minor = parse_component(parts.next(), raw)?;
        let patch = parse_component(parts.next(), raw)?;
        let revision = match parts.next() {
            Some(part) => parse_component(Some(part), raw)?,
            None => 0,
        };
        if parts.next().is_some() {
            return Err(UpdaterError::InvalidVersion(raw.to_owned()));
        }
        Ok(Self {
            raw: trimmed.to_owned(),
            major,
            minor,
            patch,
            revision,
            prerelease,
        })
    }

    pub fn as_str(&self) -> &str {
        &self.raw
    }
}

impl fmt::Display for SemanticVersion {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.raw)
    }
}

impl Ord for SemanticVersion {
    fn cmp(&self, other: &Self) -> Ordering {
        let numeric = (self.major, self.minor, self.patch, self.revision).cmp(&(
            other.major,
            other.minor,
            other.patch,
            other.revision,
        ));
        if numeric != Ordering::Equal {
            return numeric;
        }
        match (&self.prerelease, &other.prerelease) {
            (None, None) => Ordering::Equal,
            (None, Some(_)) => Ordering::Greater,
            (Some(_), None) => Ordering::Less,
            (Some(a), Some(b)) => compare_prerelease(a, b),
        }
    }
}

impl PartialOrd for SemanticVersion {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CurrentBuild {
    pub version: SemanticVersion,
    pub build: u64,
    pub commit: String,
}

impl CurrentBuild {
    pub fn new(version: &str, build: u64, commit: impl Into<String>) -> Result<Self, UpdaterError> {
        Ok(Self {
            version: SemanticVersion::parse(version)?,
            build,
            commit: commit.into(),
        })
    }

    pub fn display_version(&self) -> String {
        if self.build > 0 {
            format!("{} ({})", self.version, self.build)
        } else {
            self.version.to_string()
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UpdateRelation {
    Newer,
    UpToDate,
    Downgrade,
}

pub fn compare_release(
    current: &CurrentBuild,
    candidate_version: &SemanticVersion,
    candidate_build: u64,
) -> UpdateRelation {
    match candidate_version.cmp(&current.version) {
        Ordering::Greater => UpdateRelation::Newer,
        Ordering::Less => UpdateRelation::Downgrade,
        Ordering::Equal if current.build == 0 => UpdateRelation::UpToDate,
        Ordering::Equal => match candidate_build.cmp(&current.build) {
            Ordering::Greater => UpdateRelation::Newer,
            Ordering::Equal => UpdateRelation::UpToDate,
            Ordering::Less => UpdateRelation::Downgrade,
        },
    }
}

fn validate_safe_version_chars(trimmed: &str) -> Result<(), UpdaterError> {
    if trimmed.is_empty() || trimmed.starts_with('.') {
        return Err(UpdaterError::InvalidVersion(trimmed.to_owned()));
    }
    let valid = trimmed
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'+' | b'-'));
    if !valid {
        return Err(UpdaterError::InvalidVersion(trimmed.to_owned()));
    }
    Ok(())
}

fn parse_component(part: Option<&str>, raw: &str) -> Result<u64, UpdaterError> {
    let text = part.ok_or_else(|| UpdaterError::InvalidVersion(raw.to_owned()))?;
    if text.is_empty() {
        return Err(UpdaterError::InvalidVersion(raw.to_owned()));
    }
    text.parse::<u64>()
        .map_err(|_| UpdaterError::InvalidVersion(raw.to_owned()))
}

fn compare_prerelease(a: &str, b: &str) -> Ordering {
    let mut a_parts = a.split('.');
    let mut b_parts = b.split('.');
    loop {
        match (a_parts.next(), b_parts.next()) {
            (Some(la), Some(lb)) => {
                let ord = match (la.parse::<u64>(), lb.parse::<u64>()) {
                    (Ok(na), Ok(nb)) => na.cmp(&nb),
                    (Ok(_), Err(_)) => Ordering::Less,
                    (Err(_), Ok(_)) => Ordering::Greater,
                    (Err(_), Err(_)) => la.cmp(lb),
                };
                if ord != Ordering::Equal {
                    return ord;
                }
            }
            (None, None) => return Ordering::Equal,
            (None, Some(_)) => return Ordering::Less,
            (Some(_), None) => return Ordering::Greater,
        }
    }
}
