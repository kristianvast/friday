use friday_core::log::Log;
use friday_core::onboarding::{JumpStep, OnboardingStage, PreSignInStep};
use tauri::{
    AppHandle, LogicalPosition, LogicalSize, Manager, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder,
};

pub(crate) const ONBOARDING_WINDOW_LABEL: &str = "onboarding";

pub(crate) fn preferred_size(stage: OnboardingStage, show_jumper: bool) -> (f64, f64) {
    let apron = 56.0;
    let extra_h = if show_jumper { 52.0 } else { 0.0 };
    match stage {
        OnboardingStage::PreSignIn(step) => {
            let h = match step {
                PreSignInStep::WhatIsFriday => 420.0,
                PreSignInStep::WhereFridayLives | PreSignInStep::FridayGetsLost => 440.0,
                PreSignInStep::WhereHeardAbout
                | PreSignInStep::OpenFriday
                | PreSignInStep::Hatched
                | PreSignInStep::Subagents
                | PreSignInStep::ReadyToStart => 500.0,
                PreSignInStep::PickLanguage
                | PreSignInStep::PickVoiceLanguage
                | PreSignInStep::SkillSelection => 560.0,
            };
            (440.0 + apron, h + apron + extra_h)
        }
        OnboardingStage::NotchPermissions => (480.0 + apron, 530.0 + apron + extra_h),
        OnboardingStage::TourInvite => (420.0 + apron, 310.0 + apron + extra_h),
        OnboardingStage::Tutorial(_) => (500.0 + apron, 510.0 + apron + extra_h),
        OnboardingStage::Completed => (460.0 + apron, 420.0 + apron + extra_h),
    }
}

pub(crate) fn open(
    app: &AppHandle,
    stage: OnboardingStage,
    initial_step: Option<JumpStep>,
    clean: bool,
    show_jumper: bool,
) -> Result<WebviewWindow, String> {
    let (tx, rx) = std::sync::mpsc::channel();
    let handle = app.clone();
    app.run_on_main_thread(move || {
        let _sent = tx.send(build_or_focus(
            &handle,
            stage,
            initial_step,
            clean,
            show_jumper,
        ));
    })
    .map_err(|err| format!("schedule onboarding open: {err}"))?;
    rx.recv()
        .map_err(|err| format!("receive onboarding window: {err}"))?
}

fn build_or_focus(
    app: &AppHandle,
    stage: OnboardingStage,
    initial_step: Option<JumpStep>,
    clean: bool,
    show_jumper: bool,
) -> Result<WebviewWindow, String> {
    let (w, h) = preferred_size(stage, show_jumper && !clean);
    if let Some(existing) = app.get_webview_window(ONBOARDING_WINDOW_LABEL) {
        let _resized = existing.set_size(LogicalSize::new(w, h));
        let _centered = existing.center();
        let _shown = existing.show();
        if !clean {
            let _focused = existing.set_focus();
        }
        return Ok(existing);
    }
    let mut url = String::from("index.html?view=onboarding");
    if let Some(step) = initial_step {
        url.push_str("&step=");
        url.push_str(step.as_str());
    }
    if clean {
        url.push_str("&clean=1");
    }
    if show_jumper && !clean {
        url.push_str("&jumper=1");
    }
    let builder =
        WebviewWindowBuilder::new(app, ONBOARDING_WINDOW_LABEL, WebviewUrl::App(url.into()))
            .title("Friday")
            .inner_size(w, h)
            .decorations(false)
            .shadow(false)
            .resizable(false)
            .always_on_top(true)
            .center()
            .focused(!clean);
    #[cfg(not(target_os = "macos"))]
    let builder = {
        let builder = builder.transparent(true);
        if let Some(dir) = crate::island::webview_data_dir() {
            builder.data_directory(dir)
        } else {
            builder
        }
    };
    let window = builder
        .build()
        .map_err(|err| format!("build onboarding window: {err}"))?;
    let _shown = window.show();
    if !clean {
        let _focused = window.set_focus();
    }
    Ok(window)
}

fn resize_in_place(win: &WebviewWindow, w: f64, h: f64) {
    let before = win
        .scale_factor()
        .ok()
        .zip(win.outer_position().ok())
        .zip(win.outer_size().ok());
    let _resized = win.set_size(LogicalSize::new(w, h));
    if let Some(((scale, position), size)) = before {
        let position = position.to_logical::<f64>(scale);
        let size = size.to_logical::<f64>(scale);
        let _moved = win.set_position(LogicalPosition::new(
            position.x + (size.width - w) / 2.0,
            position.y + (size.height - h) / 2.0,
        ));
    }
}

pub(crate) fn resize_for_stage(app: &AppHandle, stage: OnboardingStage, show_jumper: bool) {
    let (w, h) = preferred_size(stage, show_jumper);
    let handle = app.clone();
    if let Err(err) = app.run_on_main_thread(move || {
        if let Some(win) = handle.get_webview_window(ONBOARDING_WINDOW_LABEL) {
            resize_in_place(&win, w, h);
        }
    }) {
        Log::write(&format!("onboarding: resize schedule failed: {err}"));
    }
}

pub(crate) fn set_on_top(app: &AppHandle, on_top: bool) {
    let handle = app.clone();
    if let Err(err) = app.run_on_main_thread(move || {
        if let Some(win) = handle.get_webview_window(ONBOARDING_WINDOW_LABEL) {
            let _set = win.set_always_on_top(on_top);
        }
    }) {
        Log::write(&format!("onboarding: on-top schedule failed: {err}"));
    }
}

pub(crate) fn resize_for_stage_sync(
    app: &AppHandle,
    win: &WebviewWindow,
    stage: OnboardingStage,
    show_jumper: bool,
) -> Result<(), String> {
    let (w, h) = preferred_size(stage, show_jumper);
    let (tx, rx) = std::sync::mpsc::channel();
    let target = win.clone();
    app.run_on_main_thread(move || {
        resize_in_place(&target, w, h);
        let _sent = tx.send(());
    })
    .map_err(|err| format!("schedule onboarding resize: {err}"))?;
    rx.recv_timeout(std::time::Duration::from_secs(5))
        .map_err(|err| format!("wait onboarding resize: {err}"))
}

pub(crate) fn close(app: &AppHandle) {
    let handle = app.clone();
    if let Err(err) = app.run_on_main_thread(move || {
        if let Some(win) = handle.get_webview_window(ONBOARDING_WINDOW_LABEL) {
            let _closed = win.close();
        }
    }) {
        Log::write(&format!("onboarding: close schedule failed: {err}"));
    }
}
