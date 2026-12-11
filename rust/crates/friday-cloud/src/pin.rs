use std::collections::{BTreeSet, HashMap};
use std::fmt;
use std::sync::{Arc, Condvar, Mutex, PoisonError};

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::{DigitallySignedStruct, SignatureScheme};
use rustls_pki_types::{CertificateDer, ServerName, UnixTime};
use tokio::runtime::{Handle, RuntimeFlavor};

use crate::der;
use crate::service::{SealedService, normalize_host_str};
use crate::tls::pin_error;

pub(crate) type ReattestFn = Arc<dyn Fn(&SealedService) -> Option<String> + Send + Sync>;
pub(crate) type UntrustedListener = Arc<dyn Fn(&str) + Send + Sync>;

#[derive(Default)]
pub(crate) struct PinState {
    pub(crate) verified: HashMap<String, String>,
    pub(crate) refused: BTreeSet<String>,
    pub(crate) untrusted_notified: bool,
    pub(crate) untrusted_listeners: Vec<UntrustedListener>,
    pending: HashMap<String, Arc<PendingAttest>>,
}

impl fmt::Debug for PinState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PinState")
            .field("verified", &self.verified)
            .field("refused", &self.refused)
            .field("untrusted_notified", &self.untrusted_notified)
            .field("listener_count", &self.untrusted_listeners.len())
            .finish_non_exhaustive()
    }
}

#[derive(Debug, Default)]
enum PendingOutcome {
    #[default]
    Running,
    Done(Option<String>),
}

#[derive(Debug, Default)]
struct PendingAttest {
    result: Mutex<PendingOutcome>,
    ready: Condvar,
}

// Mirrors `SealedCloud.urlSession(_:didReceive:completionHandler:)` in `Sealed.swift` L59-86.
pub(crate) struct PinnedVerifier {
    inner: Arc<dyn ServerCertVerifier>,
    services: Arc<Vec<SealedService>>,
    state: Arc<Mutex<PinState>>,
    reattest: ReattestFn,
}

impl fmt::Debug for PinnedVerifier {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PinnedVerifier")
            .field("services", &self.services)
            .finish_non_exhaustive()
    }
}

impl PinnedVerifier {
    pub(crate) fn new(
        inner: Arc<dyn ServerCertVerifier>,
        services: Arc<Vec<SealedService>>,
        state: Arc<Mutex<PinState>>,
        reattest: ReattestFn,
    ) -> Self {
        Self {
            inner,
            services,
            state,
            reattest,
        }
    }

    fn attest_and_check(&self, service: &SealedService, host_key: &str, leaf: &str) -> bool {
        enum Role {
            Matched,
            Leader(Arc<PendingAttest>),
            Follower(Arc<PendingAttest>),
        }

        let role = {
            let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
            if guard
                .verified
                .get(host_key)
                .is_some_and(|pinned| pinned == leaf)
            {
                Role::Matched
            } else if let Some(running) = guard.pending.get(host_key) {
                Role::Follower(Arc::clone(running))
            } else {
                let slot = Arc::new(PendingAttest::default());
                guard.pending.insert(host_key.to_owned(), Arc::clone(&slot));
                Role::Leader(slot)
            }
        };

        match role {
            Role::Matched => true,
            Role::Leader(slot) => {
                let seen = run_blocking(|| (self.reattest)(service));
                {
                    let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
                    guard.pending.remove(host_key);
                    if let Some(ref seen_leaf) = seen {
                        guard
                            .verified
                            .insert(host_key.to_owned(), seen_leaf.clone());
                    }
                }
                {
                    let mut out = slot.result.lock().unwrap_or_else(PoisonError::into_inner);
                    *out = PendingOutcome::Done(seen.clone());
                    slot.ready.notify_all();
                }
                seen.as_deref() == Some(leaf)
            }
            Role::Follower(slot) => {
                let seen = run_blocking(|| {
                    let mut out = slot.result.lock().unwrap_or_else(PoisonError::into_inner);
                    loop {
                        match &*out {
                            PendingOutcome::Running => {
                                out = slot.ready.wait(out).unwrap_or_else(PoisonError::into_inner);
                            }
                            PendingOutcome::Done(leaf_opt) => return leaf_opt.clone(),
                        }
                    }
                });
                seen.as_deref() == Some(leaf)
            }
        }
    }
}

impl ServerCertVerifier for PinnedVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        let host_key = normalize_host_str(&server_name.to_str());
        let matched_service = self.services.iter().find(|service| {
            service.base().scheme() == "https"
                && service.host_key().as_deref() == Some(host_key.as_str())
        });

        let Some(service) = matched_service else {
            return self.inner.verify_server_cert(
                end_entity,
                intermediates,
                server_name,
                ocsp_response,
                now,
            );
        };

        self.inner.verify_server_cert(
            end_entity,
            intermediates,
            server_name,
            ocsp_response,
            now,
        )?;

        let leaf = der::spki_hash(end_entity.as_ref())
            .ok_or_else(|| pin_error("could not extract sealed server SPKI hash"))?;

        if self.attest_and_check(service, &host_key, &leaf) {
            Ok(ServerCertVerified::assertion())
        } else {
            Err(pin_error(
                "sealed server TLS key failed attestation pin check",
            ))
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.inner.verify_tls12_signature(message, cert, dss)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.inner.verify_tls13_signature(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.inner.supported_verify_schemes()
    }
}

fn run_blocking<T, F: FnOnce() -> T>(f: F) -> T {
    if let Ok(handle) = Handle::try_current()
        && handle.runtime_flavor() == RuntimeFlavor::MultiThread
    {
        return tokio::task::block_in_place(f);
    }
    f()
}
