mod http;
mod key;
mod models_json;
pub mod selftest;
mod selftest_helpers;
mod selftest_stub;
mod wire;

use std::fmt;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};

use friday_setup::config::CODING_PORT;
use thiserror::Error;
use tokio::sync::oneshot;

use crate::account::Account;
use crate::home::FridayHome;
use crate::log::Log;
use crate::provider::omo_auth;
use crate::subagents::desk_locate;

pub use key::{ensure_key, key_file, omo_models_file, provider_entry};

pub const PROVIDER: &str = "friday-cloud";

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CodingModel {
    pub id: &'static str,
    pub name: &'static str,
    pub input_cost: f64,
    pub output_cost: f64,
}

pub const MODELS: &[CodingModel] = &[
    CodingModel {
        id: "gemini-4-neon",
        name: "Gemini 4 Neon (Friday Cloud)",
        input_cost: 3.0,
        output_cost: 15.0,
    },
    CodingModel {
        id: "gemini-helium",
        name: "Gemini Helium (Friday Cloud)",
        input_cost: 1.5,
        output_cost: 7.5,
    },
    CodingModel {
        id: "gemini-4-hydrogen",
        name: "Gemini 4 Hydrogen (Friday Cloud)",
        input_cost: 1.5,
        output_cost: 7.5,
    },
];

#[derive(Debug, Error)]
#[non_exhaustive]
pub enum CloudCodingError {
    #[error("No random bytes for the coding key")]
    RandomUnavailable,

    #[error("Could not access {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },

    #[error("Could not parse {path}: {source}")]
    Json {
        path: PathBuf,
        #[source]
        source: serde_json::Error,
    },

    #[error("Expected a JSON object in {path}")]
    InvalidShape { path: PathBuf },

    #[error("Could not update omo's sign-ins: {0}")]
    Auth(String),

    #[error("Could not bind loopback coding endpoint on port {port}: {source}")]
    Bind {
        port: u16,
        #[source]
        source: std::io::Error,
    },
}

pub async fn register_in_omo(
    home: &FridayHome,
    user_home: &Path,
    port: u16,
) -> Result<bool, CloudCodingError> {
    models_json::register(home, user_home, port).await
}

pub async fn unregister_from_omo(
    home: &FridayHome,
    user_home: &Path,
) -> Result<bool, CloudCodingError> {
    models_json::unregister(home, user_home).await
}

pub struct CloudCodingServer {
    port: u16,
    stop: Option<oneshot::Sender<()>>,
}

impl fmt::Debug for CloudCodingServer {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CloudCodingServer")
            .field("port", &self.port)
            .finish_non_exhaustive()
    }
}

impl CloudCodingServer {
    pub async fn start(
        account: Arc<Account>,
        user_home: &Path,
        port: u16,
    ) -> Result<Self, CloudCodingError> {
        let secret = ensure_key(user_home)?;
        let (bound_port, stop) = http::spawn_server(account, secret, port).await?;
        Ok(Self {
            port: bound_port,
            stop: Some(stop),
        })
    }

    pub const fn port(&self) -> u16 {
        self.port
    }

    pub fn stop(&mut self) {
        if let Some(tx) = self.stop.take() {
            let _stopped = tx.send(());
        }
    }
}

impl Drop for CloudCodingServer {
    fn drop(&mut self) {
        self.stop();
    }
}

pub struct CloudCodingController {
    account: Arc<Account>,
    home: FridayHome,
    user_home: PathBuf,
    port: u16,
    server: Mutex<Option<CloudCodingServer>>,
}

impl fmt::Debug for CloudCodingController {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let running = self.running_port();
        f.debug_struct("CloudCodingController")
            .field("user_home", &self.user_home)
            .field("port", &self.port)
            .field("running_port", &running)
            .finish_non_exhaustive()
    }
}

impl CloudCodingController {
    pub fn new(account: Arc<Account>, home: FridayHome) -> Self {
        Self::with_paths(account, home, omo_auth::default_user_home(), CODING_PORT)
    }

    pub fn with_paths(
        account: Arc<Account>,
        home: FridayHome,
        user_home: PathBuf,
        port: u16,
    ) -> Self {
        Self {
            account,
            home,
            user_home,
            port,
            server: Mutex::new(None),
        }
    }

    pub async fn sync_for_signed_in(&self, signed_in: bool) {
        if signed_in {
            let mut port = self.running_port();
            if port.is_none() {
                match CloudCodingServer::start(
                    Arc::clone(&self.account),
                    &self.user_home,
                    self.port,
                )
                .await
                {
                    Ok(srv) => {
                        port = Some(srv.port());
                        let mut guard = self.server.lock().unwrap_or_else(PoisonError::into_inner);
                        *guard = Some(srv);
                    }
                    Err(err) => Log::write(&format!("cloud coding: {err}")),
                }
            }
            let Some(port) = port else {
                if let Err(err) = unregister_from_omo(&self.home, &self.user_home).await {
                    Log::write(&format!("cloud coding: {err}"));
                }
                return;
            };
            let omo = omo_auth::omo_folder(&self.user_home);
            if !omo.is_dir()
                && desk_locate::installed_location().is_some()
                && let Err(err) = std::fs::create_dir_all(&omo)
            {
                Log::write(&format!(
                    "cloud coding: could not create {}: {err}",
                    omo.display()
                ));
            }
            if let Err(err) = register_in_omo(&self.home, &self.user_home, port).await {
                Log::write(&format!("cloud coding: {err}"));
            }
        } else {
            self.stop();
            if let Err(err) = unregister_from_omo(&self.home, &self.user_home).await {
                Log::write(&format!("cloud coding: {err}"));
            }
        }
    }

    fn running_port(&self) -> Option<u16> {
        self.server
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .as_ref()
            .map(CloudCodingServer::port)
    }

    pub fn stop(&self) {
        let mut guard = self.server.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(mut srv) = guard.take() {
            srv.stop();
        }
    }
}
