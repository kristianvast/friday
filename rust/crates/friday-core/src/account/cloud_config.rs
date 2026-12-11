use std::collections::BTreeSet;

use friday_cloud::SealedService;
use url::Url;

use crate::services::{
    DEFAULT_CONTEXT_URL, DEFAULT_GATEWAY_URL, context_url, gateway_url, valid_service_url,
};
use crate::settings::Settings;

struct ServiceSpec {
    name: &'static str,
    default_raw: &'static str,
    override_url: Option<Url>,
}

// Mirrors `Config.sealedServices` in `Sources/Friday/Support.swift` L83-94.
pub(crate) fn build_services_from_settings(
    settings: &Settings,
    test_overrides: bool,
) -> (Vec<SealedService>, Option<Url>) {
    let jwks = if test_overrides {
        settings
            .raw_string("attestationJWKS")
            .and_then(|raw| Url::parse(raw.trim()).ok())
    } else {
        None
    };

    let mut services = Vec::new();
    let specs = [
        ServiceSpec {
            name: "gateway",
            default_raw: option_env!("FRIDAY_GATEWAY_URL").unwrap_or(DEFAULT_GATEWAY_URL),
            override_url: gateway_url(settings),
        },
        ServiceSpec {
            name: "context",
            default_raw: option_env!("FRIDAY_CONTEXT_URL").unwrap_or(DEFAULT_CONTEXT_URL),
            override_url: context_url(settings),
        },
    ];
    for spec in specs {
        push_service_pair(
            &mut services,
            spec,
            settings,
            test_overrides && jwks.is_some(),
        );
    }

    (services, jwks)
}

pub(crate) fn same_origin(lhs: &Url, rhs: &Url) -> bool {
    lhs.scheme() == rhs.scheme()
        && normalized_host(lhs) == normalized_host(rhs)
        && lhs.port_or_known_default() == rhs.port_or_known_default()
}

pub(crate) fn normalized_host(url: &Url) -> Option<String> {
    let host = url.host_str()?;
    let stripped = host
        .strip_prefix('[')
        .and_then(|rest| rest.strip_suffix(']'))
        .unwrap_or(host);
    Some(stripped.to_ascii_lowercase())
}

fn push_service_pair(
    out: &mut Vec<SealedService>,
    spec: ServiceSpec,
    settings: &Settings,
    has_test_jwks: bool,
) {
    let override_digests = parse_override_digests(settings, spec.name);
    let register_override = has_test_jwks
        || override_digests.is_some()
        || spec
            .override_url
            .as_ref()
            .is_some_and(|u| u.scheme() == "http" && cfg!(debug_assertions));
    let digests = if cfg!(debug_assertions) {
        override_digests.unwrap_or_else(|| SealedService::released(spec.name))
    } else {
        SealedService::released(spec.name)
    };
    if let Some(default_url) = valid_service_url(spec.default_raw) {
        out.push(
            SealedService::new(default_url, digests.clone())
                .with_list(SealedService::signed_list(spec.name)),
        );
    }
    if register_override && let Some(extra) = spec.override_url {
        let duplicate = out
            .iter()
            .any(|existing| same_origin(existing.base(), &extra));
        if !duplicate {
            out.push(SealedService::new(extra, digests));
        }
    }
}

fn parse_override_digests(settings: &Settings, name: &str) -> Option<BTreeSet<String>> {
    let raw = settings.raw_string(&format!("{name}Digests"))?;
    let set: BTreeSet<String> = raw
        .split([',', '\n', ' '])
        .map(str::trim)
        .filter(|item| !item.is_empty())
        .map(str::to_owned)
        .collect();
    (!set.is_empty()).then_some(set)
}
