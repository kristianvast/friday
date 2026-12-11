use std::sync::Arc;
use std::time::Duration;

use friday_cloud::{SealedCloud, SealedService};
use serde_json::Value;
use url::Url;

use crate::services::valid_service_url;
use crate::settings::Settings;

use super::auth::with_trailing_slash;
use super::cloud_config::{build_services_from_settings, same_origin};
use super::credentials::SecretString;
use super::error::AccountError;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HostTrust {
    Sealed,
    UserConfiguredCustom,
}

#[derive(Debug, Clone)]
pub struct CloudRequest<'a> {
    pub path: &'a str,
    pub method: reqwest::Method,
    pub body: Option<&'a [u8]>,
    pub timeout: Duration,
}

impl<'a> CloudRequest<'a> {
    pub const fn post(path: &'a str, body: Option<&'a [u8]>, timeout: Duration) -> Self {
        Self {
            path,
            method: reqwest::Method::POST,
            body,
            timeout,
        }
    }

    pub const fn get(path: &'a str, timeout: Duration) -> Self {
        Self {
            path,
            method: reqwest::Method::GET,
            body: None,
            timeout,
        }
    }
}

#[derive(Debug, Clone)]
pub struct SealedRequest<'a> {
    pub url: Url,
    pub method: reqwest::Method,
    pub body: Option<&'a [u8]>,
    pub timeout: Duration,
    pub service_name: &'a str,
}

#[derive(Debug, Clone)]
pub struct SealedTransport {
    cloud: Arc<SealedCloud>,
}

impl SealedTransport {
    pub fn from_settings(settings: &Settings, test_overrides: bool) -> Result<Self, AccountError> {
        let (services, jwks) = build_services_from_settings(settings, test_overrides);
        Self::with_services(services, jwks)
    }

    pub fn with_services(
        services: Vec<SealedService>,
        jwks: Option<Url>,
    ) -> Result<Self, AccountError> {
        let cloud = SealedCloud::with_jwks(services, jwks)?;
        Ok(Self {
            cloud: Arc::new(cloud),
        })
    }

    pub fn cloud(&self) -> &Arc<SealedCloud> {
        &self.cloud
    }

    pub fn is_sealed_host(&self, url: &Url) -> bool {
        self.cloud.is_sealed_host(url)
    }

    // Allows tokens only for (a) sealed Friday Cloud hosts or (b) the user's stored custom gateway/context URL.
    pub fn ensure_allowed_host(
        &self,
        url: &Url,
        settings: &Settings,
    ) -> Result<HostTrust, AccountError> {
        if self.cloud.is_sealed_host(url) {
            return Ok(HostTrust::Sealed);
        }
        if matches_user_custom_host(url, settings) {
            return Ok(HostTrust::UserConfiguredCustom);
        }
        Err(AccountError::UnsealedHost {
            host: url.host_str().unwrap_or("unknown").to_owned(),
        })
    }

    pub async fn send(
        &self,
        req: &SealedRequest<'_>,
        token: &SecretString,
        settings: &Settings,
    ) -> Result<Vec<u8>, AccountError> {
        self.ensure_allowed_host(&req.url, settings)?;
        let response = self.dispatch(req, token).await?;
        let status = response.status().as_u16();
        let bytes = read_bytes(response, req.service_name).await?;
        check_http_response(status, &bytes, req.service_name)?;
        Ok(bytes)
    }

    pub async fn stream(
        &self,
        req: &SealedRequest<'_>,
        token: &SecretString,
        settings: &Settings,
    ) -> Result<reqwest::Response, AccountError> {
        self.ensure_allowed_host(&req.url, settings)?;
        let response = self.dispatch(req, token).await?;
        let status = response.status().as_u16();
        if status != 200 {
            let bytes = read_bytes(response, req.service_name).await?;
            check_http_response(status, &bytes, req.service_name)?;
            return Err(AccountError::ServiceError {
                status,
                message: format!("{} request failed ({status})", req.service_name),
            });
        }
        Ok(response)
    }

    async fn dispatch(
        &self,
        req: &SealedRequest<'_>,
        token: &SecretString,
    ) -> Result<reqwest::Response, AccountError> {
        let mut builder = self
            .cloud
            .client()
            .request(req.method.clone(), req.url.clone())
            .timeout(req.timeout)
            .header(
                reqwest::header::AUTHORIZATION,
                format!("Bearer {}", token.expose()),
            );
        if let Some(body) = req.body {
            builder = builder
                .header(reqwest::header::CONTENT_TYPE, "application/json")
                .body(body.to_vec());
        }
        builder.send().await.map_err(|err| {
            if req
                .url
                .host_str()
                .is_some_and(|host| self.cloud.refused(host))
            {
                return AccountError::OutdatedForCloud;
            }
            AccountError::Transport {
                service: req.service_name.to_owned(),
                detail: err.to_string(),
            }
        })
    }
}

fn matches_user_custom_host(url: &Url, settings: &Settings) -> bool {
    let custom_gw = valid_service_url(&settings.custom_gateway_url());
    if custom_gw.as_ref().is_some_and(|gw| same_origin(gw, url)) {
        return true;
    }
    let custom_ctx = valid_service_url(&settings.custom_context_url());
    custom_ctx.as_ref().is_some_and(|ctx| same_origin(ctx, url))
}

// Mirrors `Account.makeRequest` URL join in `Sources/Friday/Account.swift` L235-236.
pub fn build_service_url(base: &Url, path: &str) -> Result<Url, AccountError> {
    let root = with_trailing_slash(base);
    let trimmed = path.trim_start_matches('/');
    Url::parse(&format!("{root}v1/{trimmed}")).map_err(|_| AccountError::InvalidServiceAddress)
}

// Mirrors `Account.liveRequest` URL transform in `Sources/Friday/Account.swift` L204-209.
pub fn build_live_url(gateway: &Url) -> Result<Url, AccountError> {
    let mut url = build_service_url(gateway, "live")?;
    let ws_scheme = if url.scheme() == "http" { "ws" } else { "wss" };
    url.set_scheme(ws_scheme)
        .map_err(|()| AccountError::InvalidGatewayAddress)?;
    Ok(url)
}

pub fn check_http_response(status: u16, body: &[u8], service: &str) -> Result<(), AccountError> {
    if (200..300).contains(&status) {
        return Ok(());
    }
    let message = serde_json::from_slice::<Value>(body)
        .ok()
        .and_then(|json| {
            json.get("error")?
                .get("message")?
                .as_str()
                .map(str::to_owned)
        })
        .unwrap_or_else(|| format!("{service} request failed ({status})"));
    Err(AccountError::ServiceError { status, message })
}

async fn read_bytes(response: reqwest::Response, service: &str) -> Result<Vec<u8>, AccountError> {
    response
        .bytes()
        .await
        .map(|b| b.to_vec())
        .map_err(|err| AccountError::Transport {
            service: service.to_owned(),
            detail: err.to_string(),
        })
}
