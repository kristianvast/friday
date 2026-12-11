use std::collections::BTreeSet;
use std::sync::PoisonError;
use std::sync::atomic::Ordering;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use rsa::pkcs8::EncodePublicKey as _;
use rsa::rand_core::OsRng;
use rsa::sha2::Sha256;
use rsa::{Oaep, RsaPrivateKey, RsaPublicKey};
use rustls_pki_types::ServerName;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::TcpStream;
use tokio_rustls::TlsConnector;
use url::Url;

use crate::cloud::SealedCloud;
use crate::error::SealedError;
use crate::service::{Attested, SealedService};
use crate::test_server::{
    ServerConfig, TestCa, TestResult, make_acceptor, new_rsa_signer, spawn_jwks_server,
    spawn_tls_server,
};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn refuses_host_that_is_not_a_sealed_service() -> TestResult {
    let cloud = SealedCloud::new(vec![SealedService::default_gateway()])?;
    let unknown = Url::parse("https://unsealed.example.com")?;
    let err = cloud.attest(&unknown).await.err();
    assert!(matches!(err, Some(SealedError::NotSealedService { .. })));
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn attests_wraps_and_rejects_unattested_tls_key_change() -> TestResult {
    let ca = TestCa::new()?;
    let (cert_a, key_a, leaf_a) = ca.issue_localhost()?;
    let (cert_b, key_b, _leaf_b) = ca.issue_localhost()?;
    let (signer, jwks_json) = new_rsa_signer()?;
    let (jwks_url, _stop_jwks) = spawn_jwks_server(jwks_json).await?;

    let box_private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let box_pub = RsaPublicKey::from(&box_private);
    let box_pub_der = box_pub.to_public_key_der()?.as_bytes().to_vec();
    let box_pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&box_pub_der)
    );
    let digest = format!("sha256:{}", "e".repeat(64));

    let server = spawn_tls_server(ServerConfig {
        cert: cert_a,
        key: key_a,
        leaf_hash: leaf_a.clone(),
        signer,
        digest: digest.clone(),
        box_pub_pem,
        box_pub_der,
    })
    .await?;
    let base = Url::parse(&format!("https://127.0.0.1:{}", server.addr.port()))?;
    let service = SealedService::new(base.clone(), BTreeSet::from([digest.clone()]));
    let cloud = SealedCloud::with_test_roots(vec![service], Some(jwks_url), ca.roots)?;

    let attested = cloud.attest(&base).await?;
    assert_eq!(attested.digest(), digest);
    assert_eq!(attested.leaf(), Some(leaf_a.as_str()));

    let wrapped = cloud.wrap(b"top-secret-key", &attested)?;
    assert_eq!(
        box_private.decrypt(Oaep::new::<Sha256>(), &wrapped)?,
        b"top-secret-key"
    );

    let health = cloud.client().get(base.join("health")?).send().await?;
    assert_eq!(health.status().as_u16(), 200);

    let hits_before = {
        let mut guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = make_acceptor(cert_b, key_b)?;
        guard.fail_attest = true;
        guard.health_hits.load(Ordering::SeqCst)
    };
    let rejected = cloud.client().get(base.join("health")?).send().await;
    assert!(rejected.is_err());
    let hits_after = server
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .health_hits
        .load(Ordering::SeqCst);
    assert_eq!(hits_before, hits_after);
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn re_attests_when_sealed_server_rotates_to_valid_new_tls_key() -> TestResult {
    let ca = TestCa::new()?;
    let (cert_a, key_a, leaf_a) = ca.issue_localhost()?;
    let (cert_b, key_b, leaf_b) = ca.issue_localhost()?;
    let (signer, jwks_json) = new_rsa_signer()?;
    let (jwks_url, _stop_jwks) = spawn_jwks_server(jwks_json).await?;

    let box_private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let box_pub = RsaPublicKey::from(&box_private);
    let box_pub_der = box_pub.to_public_key_der()?.as_bytes().to_vec();
    let box_pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&box_pub_der)
    );
    let digest = format!("sha256:{}", "f".repeat(64));

    let server = spawn_tls_server(ServerConfig {
        cert: cert_a,
        key: key_a,
        leaf_hash: leaf_a,
        signer,
        digest: digest.clone(),
        box_pub_pem,
        box_pub_der,
    })
    .await?;
    let base = Url::parse(&format!("https://127.0.0.1:{}", server.addr.port()))?;
    let service = SealedService::new(base.clone(), BTreeSet::from([digest]));
    let cloud = SealedCloud::with_test_roots(vec![service], Some(jwks_url), ca.roots)?;

    let first = cloud.client().get(base.join("health")?).send().await?;
    assert_eq!(first.status().as_u16(), 200);

    {
        let mut guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = make_acceptor(cert_b, key_b)?;
        guard.leaf_for_token = leaf_b;
    }

    let rotated = cloud.client().get(base.join("health")?).send().await?;
    assert_eq!(rotated.status().as_u16(), 200);
    Ok(())
}

#[test]
fn wrap_encrypts_with_oaep_sha256_and_refuses_missing_key() -> TestResult {
    let box_private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let box_spki = RsaPublicKey::from(&box_private).to_public_key_der()?;
    let cloud = SealedCloud::new(Vec::new())?;
    let attested = Attested::new(
        format!("sha256:{}", "a".repeat(64)),
        Some(box_spki.as_bytes().to_vec()),
        None,
    );
    let secret = b"friday-vault-key-32-bytes-secret";
    let wrapped = cloud.wrap(secret, &attested)?;
    let unwrapped = box_private.decrypt(Oaep::new::<Sha256>(), &wrapped)?;
    assert_eq!(unwrapped.as_slice(), secret);

    let keyless = Attested::new(format!("sha256:{}", "a".repeat(64)), None, None);
    assert!(matches!(
        cloud.wrap(secret, &keyless),
        Err(SealedError::WrapFailed)
    ));
    Ok(())
}

#[test]
fn embeds_released_digests_and_filters_by_prefix_and_length() {
    assert!(!SealedService::released("gateway").is_empty());
    assert!(!SealedService::released("context").is_empty());
    assert!(SealedService::released("other").is_empty());

    let valid = format!("sha256:{}", "a".repeat(64));
    let short = format!("sha256:{}", "a".repeat(63));
    let parsed =
        SealedService::parse_released(&format!("{valid}\n{short}\nmd5:{}\n", "b".repeat(64)));
    assert_eq!(parsed, BTreeSet::from([valid]));
}

#[test]
fn trusts_committed_signed_lists_only_as_signed_and_for_their_own_server() {
    let lists: [(&str, &[u8], &[u8]); 2] = [
        (
            "gateway",
            include_bytes!("../../../../FridayChat/Sources/FridayChat/Released/gateway.txt"),
            include_bytes!("../../../../FridayChat/Sources/FridayChat/Released/gateway.txt.sig"),
        ),
        (
            "context",
            include_bytes!("../../../../FridayChat/Sources/FridayChat/Released/context.txt"),
            include_bytes!("../../../../FridayChat/Sources/FridayChat/Released/context.txt.sig"),
        ),
    ];
    for (name, text, signature) in lists {
        assert_eq!(
            SealedService::verify_signed(text, signature, name),
            Some(SealedService::released(name))
        );
        let mut tampered = text.to_vec();
        tampered.extend_from_slice(format!("sha256:{}\n", "e".repeat(64)).as_bytes());
        assert_eq!(
            SealedService::verify_signed(&tampered, signature, name),
            None
        );
        let other = if name == "gateway" {
            "context"
        } else {
            "gateway"
        };
        assert_eq!(SealedService::verify_signed(text, signature, other), None);
    }
}

#[test]
fn is_sealed_host_matches_scheme_host_and_port() -> TestResult {
    let cloud = SealedCloud::new(vec![
        SealedService::default_gateway(),
        SealedService::default_context(),
    ])?;
    assert!(cloud.is_sealed_host(&Url::parse(
        "https://gateway.friday.vastveit.dev/v1/access"
    )?));
    assert!(cloud.is_sealed_host(&Url::parse(
        "https://GATEWAY.FRIDAY.VASTVEIT.DEV:443/health"
    )?));
    assert!(cloud.is_sealed_host(&Url::parse(
        "https://context.friday.vastveit.dev/v1/context"
    )?));
    assert!(!cloud.is_sealed_host(&Url::parse("http://gateway.friday.vastveit.dev/v1/access")?));
    assert!(!cloud.is_sealed_host(&Url::parse("https://gateway.friday.vastveit.dev:8443/")?));
    assert!(!cloud.is_sealed_host(&Url::parse("https://unsealed.example.com/v1/access")?));
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn websocket_tls_handshake_is_refused_after_unattested_key_change() -> TestResult {
    let ca = TestCa::new()?;
    let (cert_a, key_a, leaf_a) = ca.issue_localhost()?;
    let (cert_b, key_b, _leaf_b) = ca.issue_localhost()?;
    let (signer, jwks_json) = new_rsa_signer()?;
    let (jwks_url, _stop_jwks) = spawn_jwks_server(jwks_json).await?;

    let box_private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let box_pub_der = RsaPublicKey::from(&box_private)
        .to_public_key_der()?
        .as_bytes()
        .to_vec();
    let box_pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&box_pub_der)
    );
    let digest = format!("sha256:{}", "d".repeat(64));

    let server = spawn_tls_server(ServerConfig {
        cert: cert_a,
        key: key_a,
        leaf_hash: leaf_a,
        signer,
        digest: digest.clone(),
        box_pub_pem,
        box_pub_der,
    })
    .await?;
    let base = Url::parse(&format!("https://127.0.0.1:{}", server.addr.port()))?;
    let service = SealedService::new(base.clone(), BTreeSet::from([digest]));
    let cloud = SealedCloud::with_test_roots(vec![service], Some(jwks_url), ca.roots)?;

    let connector = TlsConnector::from(cloud.pinned_tls_config());
    let server_name = ServerName::try_from("127.0.0.1")?;
    let tcp = TcpStream::connect(server.addr).await?;
    let mut tls = connector.connect(server_name.clone(), tcp).await?;
    let upgrade = format!(
        "GET /v1/live HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n",
        server.addr.port()
    );
    tls.write_all(upgrade.as_bytes()).await?;
    let mut reply = [0u8; 256];
    let n = tls.read(&mut reply).await?;
    assert!(
        String::from_utf8_lossy(reply.get(..n).unwrap_or_default()).starts_with("HTTP/1.1 101")
    );

    let hits_before = {
        let mut guard = server.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.acceptor = make_acceptor(cert_b, key_b)?;
        guard.fail_attest = true;
        guard.health_hits.load(Ordering::SeqCst)
    };
    let tcp_after = TcpStream::connect(server.addr).await?;
    let rejected = connector.connect(server_name, tcp_after).await;
    assert!(rejected.is_err());
    let hits_after = server
        .state
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .health_hits
        .load(Ordering::SeqCst);
    assert_eq!(hits_before, hits_after);
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn unreleased_digest_records_refused_and_notifies_once_per_launch() -> TestResult {
    let ca = TestCa::new()?;
    let (cert, key, leaf) = ca.issue_localhost()?;
    let (signer, jwks_json) = new_rsa_signer()?;
    let (jwks_url, _stop_jwks) = spawn_jwks_server(jwks_json).await?;

    let box_private = RsaPrivateKey::new(&mut OsRng, 2048)?;
    let box_pub_der = RsaPublicKey::from(&box_private)
        .to_public_key_der()?
        .as_bytes()
        .to_vec();
    let box_pub_pem = format!(
        "-----BEGIN PUBLIC KEY-----\n{}\n-----END PUBLIC KEY-----\n",
        STANDARD.encode(&box_pub_der)
    );
    let allowed = format!("sha256:{}", "1".repeat(64));
    let unreleased = format!("sha256:{}", "2".repeat(64));

    let server = spawn_tls_server(ServerConfig {
        cert,
        key,
        leaf_hash: leaf,
        signer,
        digest: unreleased,
        box_pub_pem,
        box_pub_der,
    })
    .await?;
    let base = Url::parse(&format!("https://127.0.0.1:{}", server.addr.port()))?;
    let service = SealedService::new(base.clone(), BTreeSet::from([allowed.clone()]));
    let cloud = SealedCloud::with_test_roots(vec![service], Some(jwks_url), ca.roots)?;

    let notified = std::sync::Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
    let notified_cb = std::sync::Arc::clone(&notified);
    cloud.on_untrusted(move |host| {
        notified_cb
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push(host.to_owned());
    });

    assert!(!cloud.refused("127.0.0.1"));
    let first = cloud.attest(&base).await;
    assert!(matches!(first, Err(SealedError::UnreleasedDigest)));
    assert!(cloud.refused("127.0.0.1"));

    // A second TLS request hits the pinned verifier, stays refused, and does not re-fire the event.
    let second = cloud.client().get(base.join("health")?).send().await;
    assert!(second.is_err());
    assert!(cloud.refused("127.0.0.1"));
    assert_eq!(
        *notified.lock().unwrap_or_else(PoisonError::into_inner),
        vec!["127.0.0.1".to_owned()]
    );
    Ok(())
}
