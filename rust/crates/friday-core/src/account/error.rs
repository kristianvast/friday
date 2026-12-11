use std::path::PathBuf;

use friday_cloud::SealedError;
use thiserror::Error;

// Error messages intentionally omit refresh tokens, ID tokens, and secrets.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum AccountError {
    #[error("Sign in to Friday first")]
    NotSignedIn,

    #[error("Friday gateway is not configured")]
    GatewayNotConfigured,

    #[error("Cloud context is not configured")]
    ContextNotConfigured,

    #[error("Cloud context is paused while using a local model.")]
    CloudContextPausedForLocalModel,

    #[error("Invalid service address")]
    InvalidServiceAddress,

    #[error("Invalid Friday gateway address")]
    InvalidGatewayAddress,

    #[error("Refused to send credentials to unsealed host: {host}")]
    UnsealedHost { host: String },

    #[error("Could not generate secure sign-in state")]
    RandomUnavailable,

    #[error("Could not open sign-in URL in browser: {detail}")]
    BrowserOpenFailed { detail: String },

    #[error("Firebase API key is not configured")]
    MissingFirebaseApiKey,

    #[error("Invalid Firebase endpoint")]
    InvalidFirebaseEndpoint,

    #[error("Could not configure HTTP client: {detail}")]
    HttpClientConfig { detail: String },

    #[error("Firebase could not refresh the session. Try signing in again.")]
    RefreshFailed,

    #[error("Sign-in refresh was cancelled")]
    Cancelled,

    #[error("Friday needs an update to keep using Friday Cloud. Updating now.")]
    OutdatedForCloud,

    #[error("{service} request failed: {detail}")]
    Transport { service: String, detail: String },

    #[error("{message}")]
    ServiceError { status: u16, message: String },

    #[error("Sealed cloud configuration failed: {0}")]
    Sealed(#[from] SealedError),

    #[error("Could not write {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },

    #[error("Could not serialize account credentials: {0}")]
    Json(#[from] serde_json::Error),

    #[error("Could not update settings: {0}")]
    Settings(#[from] crate::error::CoreError),
}
