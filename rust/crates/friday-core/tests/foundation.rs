use std::collections::BTreeMap;
use std::error::Error;
use std::fs;
use std::sync::Arc;
use std::thread;

use friday_core::env::{DEFAULT_WAKE_PHRASE, DEFAULT_WRITER_EDIT_RULES, DEFAULT_WRITER_TAP_RULES};
use friday_core::selftest::Registry;
use friday_core::services::{resolve_service_url, valid_service_url};
use friday_core::settings::{parse_bool, parse_cli_overrides};
use friday_core::{CoreError, FridayHome, Logger, Settings, SpeechEngine, WakeChange};
use tempfile::TempDir;

type TestResult = Result<(), Box<dyn Error>>;

#[test]
fn home_resolution_uses_override_or_data_dir_and_creates_folder() -> TestResult {
    let dir = TempDir::new()?;
    let override_path = dir.path().join("custom-home");
    let resolved =
        FridayHome::resolve_with(override_path.to_str(), Some(dir.path().join("ignored")))?;
    assert_eq!(resolved.path(), override_path.as_path());
    assert!(override_path.is_dir());

    let data_base = dir.path().join("data");
    let fallback = FridayHome::resolve_with(Some(""), Some(data_base.clone()))?;
    assert_eq!(fallback.path(), data_base.join("Friday").as_path());
    assert!(data_base.join("Friday").is_dir());

    let missing = FridayHome::resolve_with(None, None);
    assert!(matches!(missing, Err(CoreError::NoDataDir)));
    Ok(())
}

#[test]
fn settings_cli_overrides_layer_without_persisting() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let args = vec![
        "-speechEngine",
        "apple",
        "-gatewayURL",
        "http://127.0.0.1:8787",
        "-wakeWord",
        "<false/>",
        "-skippedUpdateBuild",
        "42",
    ];
    let overrides = parse_cli_overrides(&args);
    let settings = Settings::load(&home, overrides)?;

    assert_eq!(settings.speech_engine(), SpeechEngine::Apple);
    assert_eq!(settings.custom_gateway_url(), "http://127.0.0.1:8787");
    assert!(!settings.wake_word());
    assert_eq!(settings.skipped_update_build(), 42);

    settings.set_voice("Kore")?;
    let reloaded = Settings::load(&home, BTreeMap::new())?;
    assert_eq!(reloaded.voice(), "Kore");
    assert_eq!(reloaded.speech_engine(), SpeechEngine::Parakeet);
    assert_eq!(reloaded.custom_gateway_url(), "");
    assert!(reloaded.wake_word());
    assert_eq!(reloaded.skipped_update_build(), 0);
    assert!(reloaded.auto_update());
    reloaded.set_auto_update(false)?;
    let reloaded_again = Settings::load(&home, BTreeMap::new())?;
    assert!(!reloaded_again.auto_update());
    Ok(())
}

#[test]
fn parse_bool_accepts_all_mac_and_cli_forms() {
    for truthy in ["true", "TRUE", "1", "yes", "Yes", "<true/>", " <TRUE/> "] {
        assert_eq!(parse_bool(truthy), Some(true), "expected true for {truthy}");
    }
    for falsy in ["false", "FALSE", "0", "no", "No", "<false/>", " <FALSE/> "] {
        assert_eq!(parse_bool(falsy), Some(false), "expected false for {falsy}");
    }
    for invalid in ["", "maybe", "2", "truth"] {
        assert_eq!(parse_bool(invalid), None, "expected None for {invalid}");
    }
}

#[test]
fn settings_cleanup_rules_and_wake_notifications() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Settings::load(&home, BTreeMap::new())?;
    let mut rx = settings.subscribe_wake_changes();

    settings.set_custom_gateway_url("  https://gw.example.com  \n")?;
    assert_eq!(settings.custom_gateway_url(), "https://gw.example.com");
    assert!(settings.using_custom_gateway());
    settings.set_custom_gateway_url("   ")?;
    assert_eq!(settings.custom_gateway_url(), "");
    assert!(!settings.using_custom_gateway());

    settings.set_github_username("  @@octocat@@ ")?;
    assert_eq!(settings.github_username(), "octocat");
    settings.set_github_username("@@@")?;
    assert_eq!(settings.github_username(), "");

    settings.set_app_language("  nb ")?;
    assert_eq!(settings.app_language(), "nb");
    assert_eq!(settings.spoken_language(), "nb");
    settings.set_app_language("  ")?;
    assert_eq!(settings.app_language(), "en");

    settings.set_voice_language("  es  ")?;
    assert_eq!(settings.voice_language(), "es");
    assert_eq!(settings.spoken_language(), "es");
    assert_eq!(rx.try_recv()?, WakeChange::VoiceLanguage);
    settings.set_voice_language(" ")?;
    assert_eq!(settings.voice_language(), "auto");
    assert_eq!(rx.try_recv()?, WakeChange::VoiceLanguage);

    settings.set_wake_phrase("  Hello Computer  ")?;
    assert_eq!(settings.wake_phrase(), "Hello Computer");
    assert_eq!(rx.try_recv()?, WakeChange::WakePhrase);
    settings.set_wake_phrase("   ")?;
    assert_eq!(settings.wake_phrase(), DEFAULT_WAKE_PHRASE);
    assert_eq!(rx.try_recv()?, WakeChange::WakePhrase);

    settings.set_wake_word(false)?;
    assert_eq!(rx.try_recv()?, WakeChange::WakeWord);
    settings.set_speech_engine(SpeechEngine::Apple)?;
    assert_eq!(rx.try_recv()?, WakeChange::SpeechEngine);

    settings.set_writer_edit_rules("custom rule")?;
    assert_eq!(settings.writer_edit_rules(), "custom rule");
    settings.set_writer_edit_rules(DEFAULT_WRITER_EDIT_RULES)?;
    assert_eq!(settings.writer_edit_rules(), DEFAULT_WRITER_EDIT_RULES);
    let json_text = fs::read_to_string(settings.path())?;
    assert!(!json_text.contains("writerEditRules"));

    settings.set_writer_tap_rules("custom tap")?;
    settings.set_writer_tap_rules("  ")?;
    assert_eq!(settings.writer_tap_rules(), DEFAULT_WRITER_TAP_RULES);

    settings.set_agent_idle_threshold_seconds(0.0)?;
    assert!((settings.agent_idle_threshold_seconds() - 120.0).abs() < f64::EPSILON);
    settings.set_phone_fallback_seconds(-5.0)?;
    assert!((settings.phone_fallback_seconds() - 45.0).abs() < f64::EPSILON);
    Ok(())
}

#[test]
fn valid_service_url_accepts_and_refuses_exact_forms() {
    for ok in [
        "https://gateway.friday.vastveit.dev",
        "  https://example.com/v1  ",
        "http://localhost:8787",
        "http://127.0.0.1:8787/path",
        "http://[::1]:8787",
    ] {
        assert!(valid_service_url(ok).is_some(), "should accept {ok}");
    }

    for bad in [
        "",
        "http://example.com",
        "http://127.0.0.2:8787",
        "ftp://example.com",
        "https://user@example.com",
        "https://user:pass@example.com",
        "https://@example.com",
        "https://example.com?x=1",
        "https://example.com?",
        "https://example.com#frag",
        "https://example.com#",
        "https://",
        "not a url",
    ] {
        assert!(valid_service_url(bad).is_none(), "should refuse {bad}");
    }
}

#[test]
fn resolve_service_url_follows_setting_then_build_then_fallback() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let settings = Settings::load(&home, BTreeMap::new())?;

    let from_fallback = resolve_service_url(&settings, "gatewayURL", None, "https://fallback.test")
        .ok_or("expected fallback URL")?;
    assert_eq!(from_fallback.as_str(), "https://fallback.test/");

    let from_build = resolve_service_url(
        &settings,
        "gatewayURL",
        Some("https://build.test"),
        "https://fallback.test",
    )
    .ok_or("expected build URL")?;
    assert_eq!(from_build.as_str(), "https://build.test/");

    settings.set_custom_gateway_url("http://127.0.0.1:9999")?;
    let from_setting = resolve_service_url(
        &settings,
        "gatewayURL",
        Some("https://build.test"),
        "https://fallback.test",
    )
    .ok_or("expected setting URL")?;
    assert_eq!(from_setting.as_str(), "http://127.0.0.1:9999/");
    Ok(())
}

#[test]
fn logger_formats_timestamp_and_is_thread_safe() -> TestResult {
    let dir = TempDir::new()?;
    let home = FridayHome::resolve_with(dir.path().to_str(), None)?;
    let logger = Arc::new(Logger::new(&home));

    let mut handles = Vec::new();
    for idx in 0..8 {
        let log = Arc::clone(&logger);
        handles.push(thread::spawn(move || {
            log.write(&format!("thread-msg-{idx}"));
        }));
    }
    for handle in handles {
        assert!(handle.join().is_ok());
    }

    let contents = fs::read_to_string(logger.path())?;
    let lines: Vec<&str> = contents.lines().collect();
    assert_eq!(lines.len(), 8);
    let stamp_re = regex::Regex::new(r"^\d{2}:\d{2}:\d{2}\.\d{3} thread-msg-\d$")?;
    for line in lines {
        assert!(stamp_re.is_match(line), "bad log line format: {line}");
    }
    Ok(())
}

#[tokio::test]
async fn selftest_runner_output_exit_codes_and_scratch_home_guard() -> TestResult {
    let dir = TempDir::new()?;
    let scratch = dir.path().to_str().ok_or("non-utf8 tempdir")?;

    let mut registry = Registry::new();
    registry.register("pass-case", |ctx| {
        Box::pin(async move { ctx.settings.speech_engine() == SpeechEngine::Apple })
    });
    registry.register("fail-case", |_| Box::pin(async { false }));

    let mut out = Vec::new();
    let code = registry
        .run_to_writer(
            "pass-case",
            &["-speechEngine".to_owned(), "apple".to_owned()],
            Some(scratch),
            &mut out,
        )
        .await;
    assert_eq!(code, 0);
    assert_eq!(
        String::from_utf8(out)?.lines().last(),
        Some("SELFTEST PASS pass-case")
    );

    let mut out = Vec::new();
    let code = registry
        .run_to_writer("fail-case", &[], Some(scratch), &mut out)
        .await;
    assert_eq!(code, 1);
    assert_eq!(
        String::from_utf8(out)?.lines().last(),
        Some("SELFTEST FAIL fail-case")
    );

    let mut out = Vec::new();
    let code = registry
        .run_to_writer("missing-case", &[], Some(scratch), &mut out)
        .await;
    assert_eq!(code, 2);
    let text = String::from_utf8(out)?;
    assert!(text.contains("pass-case") && text.contains("fail-case"));

    let mut out = Vec::new();
    let code = registry
        .run_to_writer("pass-case", &[], None, &mut out)
        .await;
    assert_eq!(code, 1);
    assert_eq!(
        String::from_utf8(out)?.lines().last(),
        Some("SELFTEST FAIL pass-case")
    );
    Ok(())
}
