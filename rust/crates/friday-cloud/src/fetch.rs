use std::collections::BTreeSet;
use std::sync::{Arc, PoisonError};
use std::time::{Duration, SystemTime};

use rsa::rand_core::{OsRng, RngCore as _};
use rustls::RootCertStore;
use serde_json::{Map, Value};
use url::Url;

use crate::der;
use crate::error::SealedError;
use crate::service::{Attested, SealedService};
use crate::tls::{self, LeafWatch};
use crate::verify::{self, ISSUER, Jwk, VerifyInput};

pub(crate) const CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
const ATTEST_TIMEOUT: Duration = Duration::from_secs(30);

// Mirrors `SealedCloud.fetch` in `Sealed.swift` L88-107.
pub(crate) async fn fetch_attestation(
    service: &SealedService,
    jwks_override: Option<&Url>,
    roots: &Arc<RootCertStore>,
) -> Result<Attested, SealedError> {
    let nonce = random_nonce()?;
    let inner_verifier = tls::build_webpki_verifier(roots)?;
    let (watch, seen_leaf) = LeafWatch::new(inner_verifier);
    let tls_config = tls::build_rustls_config(Arc::new(watch))?;

    let ephemeral = reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(ATTEST_TIMEOUT)
        .tls_backend_preconfigured(tls_config)
        .build()
        .map_err(|err| SealedError::TlsConfig {
            detail: err.to_string(),
        })?;

    let base_str = service.base().as_str();
    let root = if base_str.ends_with('/') {
        base_str.to_owned()
    } else {
        format!("{base_str}/")
    };
    let attest_url = Url::parse(&format!("{root}v1/attest?nonce={nonce}"))
        .map_err(|_| SealedError::InvalidServiceAddress)?;

    let host_label = service.base().host_str().unwrap_or("The server").to_owned();

    let response = ephemeral
        .get(attest_url)
        .send()
        .await
        .map_err(|source| SealedError::Http {
            host: host_label.clone(),
            source,
        })?;

    let status = response.status().as_u16();
    if status != 200 {
        return Err(SealedError::AttestationHttpStatus {
            host: host_label,
            status,
        });
    }

    let body_bytes = response.bytes().await.map_err(|source| SealedError::Http {
        host: host_label.clone(),
        source,
    })?;
    let reply =
        parse_json_object(&body_bytes).ok_or_else(|| SealedError::InvalidAttestationResponse {
            host: host_label.clone(),
        })?;
    let Some(token) = reply.get("token").and_then(Value::as_str) else {
        return Err(SealedError::InvalidAttestationResponse { host: host_label });
    };

    let leaf = seen_leaf
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone();
    if service.base().scheme() == "https" && leaf.is_none() {
        return Err(SealedError::MissingTlsLeaf);
    }

    let public_key = reply
        .get("publicKey")
        .and_then(Value::as_str)
        .and_then(der::pem_body);
    let keys = fetch_jwks(jwks_override, roots).await?;
    let check = |digests: &BTreeSet<String>| {
        verify::verify_attestation_token(&VerifyInput {
            token,
            nonce: &nonce,
            leaf: leaf.as_deref(),
            public_key: public_key.as_deref(),
            audience: service.base(),
            digests,
            keys: &keys,
            now: SystemTime::now(),
        })
    };
    let digest = match (check(service.digests()), service.list()) {
        (Err(SealedError::UnreleasedDigest), Some(list)) => {
            let mut digests = service.digests().clone();
            digests.extend(fetch_signed_list(list, roots).await);
            check(&digests)?
        }
        (result, _) => result?,
    };

    Ok(Attested::new(digest, public_key, leaf))
}

// Mirrors `SealedService.signedDigests` in `Sealed.swift`: any failure trusts nothing extra.
async fn fetch_signed_list(list: &Url, roots: &Arc<RootCertStore>) -> BTreeSet<String> {
    let Ok(tls_config) = tls::build_plain_rustls_config(roots) else {
        return BTreeSet::new();
    };
    let Ok(http) = reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(ATTEST_TIMEOUT)
        .tls_backend_preconfigured(tls_config)
        .build()
    else {
        return BTreeSet::new();
    };
    let load = |url: Url| {
        let http = http.clone();
        async move {
            let response = http.get(url).send().await.ok()?;
            if response.status().as_u16() != 200 {
                return None;
            }
            response.bytes().await.ok()
        }
    };
    let name = list
        .path_segments()
        .and_then(|mut segments| segments.next_back())
        .and_then(|file| file.strip_suffix(".txt"))
        .unwrap_or_default()
        .to_owned();
    let Ok(signature_url) = Url::parse(&format!("{list}.sig")) else {
        return BTreeSet::new();
    };
    let (Some(text), Some(signature)) = (load(list.clone()).await, load(signature_url).await)
    else {
        return BTreeSet::new();
    };
    SealedService::verify_signed(&text, &signature, &name).unwrap_or_default()
}

// Mirrors `SealedCloud.attestationKeys` and `fetchJSON` in `Sealed.swift` L141-157.
async fn fetch_jwks(
    jwks_override: Option<&Url>,
    roots: &Arc<RootCertStore>,
) -> Result<Vec<Jwk>, SealedError> {
    let tls_config = tls::build_plain_rustls_config(roots)?;
    let http = reqwest::Client::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(ATTEST_TIMEOUT)
        .tls_backend_preconfigured(tls_config)
        .build()
        .map_err(|err| SealedError::TlsConfig {
            detail: err.to_string(),
        })?;

    let source = if let Some(url) = jwks_override {
        url.clone()
    } else {
        let discovery = Url::parse(&format!("{ISSUER}/.well-known/openid-configuration"))
            .map_err(|_| SealedError::JwksUnavailable)?;
        let doc = fetch_json_object(&http, &discovery).await?;
        let uri = doc
            .get("jwks_uri")
            .and_then(Value::as_str)
            .ok_or(SealedError::JwksUnavailable)?;
        Url::parse(uri).map_err(|_| SealedError::JwksUnavailable)?
    };

    let doc = fetch_json_object(&http, &source).await?;
    let Some(raw_keys) = doc.get("keys").and_then(Value::as_array) else {
        return Ok(Vec::new());
    };
    let mut keys = Vec::with_capacity(raw_keys.len());
    for entry in raw_keys {
        if let Ok(jwk) = serde_json::from_value::<Jwk>(entry.clone()) {
            keys.push(jwk);
        }
    }
    Ok(keys)
}

async fn fetch_json_object(
    http: &reqwest::Client,
    url: &Url,
) -> Result<Map<String, Value>, SealedError> {
    let host_label = url.host_str().unwrap_or("the attestation keys").to_owned();
    let response = http
        .get(url.clone())
        .send()
        .await
        .map_err(|source| SealedError::Http {
            host: host_label.clone(),
            source,
        })?;
    let status = response.status().as_u16();
    if status != 200 {
        return Err(SealedError::JwksHttpStatus {
            host: host_label,
            status,
        });
    }
    let bytes = response.bytes().await.map_err(|source| SealedError::Http {
        host: host_label.clone(),
        source,
    })?;
    parse_json_object(&bytes).ok_or(SealedError::InvalidJwksResponse { host: host_label })
}

fn parse_json_object(bytes: &[u8]) -> Option<Map<String, Value>> {
    match serde_json::from_slice::<Value>(bytes).ok()? {
        Value::Object(map) => Some(map),
        _ => None,
    }
}

fn random_nonce() -> Result<String, SealedError> {
    let mut bytes = [0u8; 32];
    OsRng
        .try_fill_bytes(&mut bytes)
        .map_err(|_| SealedError::RandomUnavailable)?;
    Ok(der::base64url_encode(&bytes))
}
