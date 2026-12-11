use std::collections::BTreeSet;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use ring::signature::{ED25519, UnparsedPublicKey};
use url::Url;

pub const DEFAULT_GATEWAY_URL: &str = "https://gateway.friday.vastveit.dev";
pub const DEFAULT_CONTEXT_URL: &str = "https://context.friday.vastveit.dev";

// Embedded directly from the single source of truth written by `server/deploy-box.sh`.
const RELEASED_GATEWAY_TXT: &str =
    include_str!("../../../../FridayChat/Sources/FridayChat/Released/gateway.txt");
const RELEASED_CONTEXT_TXT: &str =
    include_str!("../../../../FridayChat/Sources/FridayChat/Released/context.txt");
// Signs the lists `server/deploy-box.sh` writes and `scripts/release.sh` serves at /sealed/.
const RELEASE_KEY_PEM: &str = include_str!("../../../installer/release-key.pub.pem");
const SIGNED_LIST_BASE: &str = "https://friday.vastveit.dev/sealed/";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SealedService {
    base: Url,
    digests: BTreeSet<String>,
    list: Option<Url>,
}

impl SealedService {
    pub fn new(base: Url, digests: BTreeSet<String>) -> Self {
        Self {
            base,
            digests,
            list: None,
        }
    }

    // Also trust digests from this signed list, so a new box needs no app update.
    #[must_use]
    pub fn with_list(mut self, list: Option<Url>) -> Self {
        self.list = list;
        self
    }

    pub fn signed_list(name: &str) -> Option<Url> {
        Url::parse(&format!("{SIGNED_LIST_BASE}{name}.txt")).ok()
    }

    pub fn list(&self) -> Option<&Url> {
        self.list.as_ref()
    }

    // Mirrors `SealedService.signed` in `Sealed.swift`: Ed25519 over "friday-released:<name>\n" + list.
    pub(crate) fn verify_signed(
        text: &[u8],
        signature: &[u8],
        name: &str,
    ) -> Option<BTreeSet<String>> {
        let spki: String = RELEASE_KEY_PEM
            .lines()
            .filter(|line| !line.starts_with("-----"))
            .collect();
        let spki = STANDARD.decode(spki.trim()).ok()?;
        let key = spki.get(spki.len().checked_sub(32)?..)?;
        let signature = STANDARD
            .decode(std::str::from_utf8(signature).ok()?.trim())
            .ok()?;
        let mut message = format!("friday-released:{name}\n").into_bytes();
        message.extend_from_slice(text);
        UnparsedPublicKey::new(&ED25519, key)
            .verify(&message, &signature)
            .ok()?;
        Some(Self::parse_released(std::str::from_utf8(text).ok()?))
    }

    #[expect(clippy::missing_panics_doc, reason = "constant HTTPS URL")]
    pub fn default_gateway() -> Self {
        #[expect(clippy::expect_used, reason = "constant HTTPS URL")]
        let base = Url::parse(DEFAULT_GATEWAY_URL).expect("valid DEFAULT_GATEWAY_URL");
        Self::new(base, Self::released_gateway()).with_list(Self::signed_list("gateway"))
    }

    #[expect(clippy::missing_panics_doc, reason = "constant HTTPS URL")]
    pub fn default_context() -> Self {
        #[expect(clippy::expect_used, reason = "constant HTTPS URL")]
        let base = Url::parse(DEFAULT_CONTEXT_URL).expect("valid DEFAULT_CONTEXT_URL");
        Self::new(base, Self::released_context()).with_list(Self::signed_list("context"))
    }

    pub fn base(&self) -> &Url {
        &self.base
    }

    pub fn digests(&self) -> &BTreeSet<String> {
        &self.digests
    }

    pub fn released(name: &str) -> BTreeSet<String> {
        match name {
            "gateway" => Self::released_gateway(),
            "context" => Self::released_context(),
            _ => BTreeSet::new(),
        }
    }

    pub fn released_gateway() -> BTreeSet<String> {
        Self::parse_released(RELEASED_GATEWAY_TXT)
    }

    pub fn released_context() -> BTreeSet<String> {
        Self::parse_released(RELEASED_CONTEXT_TXT)
    }

    // Mirrors `SealedService.released` in `Sealed.swift` L17: prefix + exact char count 71.
    pub(crate) fn parse_released(text: &str) -> BTreeSet<String> {
        text.lines()
            .filter(|line| line.starts_with("sha256:") && line.chars().count() == 71)
            .map(ToOwned::to_owned)
            .collect()
    }

    pub(crate) fn host_key(&self) -> Option<String> {
        normalized_host(&self.base)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Attested {
    digest: String,
    public_key: Option<Vec<u8>>,
    leaf: Option<String>,
}

impl Attested {
    pub(crate) fn new(digest: String, public_key: Option<Vec<u8>>, leaf: Option<String>) -> Self {
        Self {
            digest,
            public_key,
            leaf,
        }
    }

    pub fn digest(&self) -> &str {
        &self.digest
    }

    pub fn public_key(&self) -> Option<&[u8]> {
        self.public_key.as_deref()
    }

    pub fn leaf(&self) -> Option<&str> {
        self.leaf.as_deref()
    }
}

pub(crate) fn normalized_host(url: &Url) -> Option<String> {
    let host = url.host_str()?;
    Some(normalize_host_str(host))
}

pub(crate) fn normalize_host_str(host: &str) -> String {
    let stripped = host
        .strip_prefix('[')
        .and_then(|rest| rest.strip_suffix(']'))
        .unwrap_or(host);
    stripped.to_ascii_lowercase()
}
