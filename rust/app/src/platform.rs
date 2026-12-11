use std::sync::Arc;

use friday_platform::{
    ActivitySource, DesktopEnv, Input, PlatformError, Screen, TalkKey, TextField,
};

pub(crate) fn claim_taskbar_identity() {
    #[cfg(windows)]
    if let Err(err) = friday_platform_windows::claim_taskbar_identity() {
        friday_core::log::Log::write(&format!("app: taskbar identity not set: {err}"));
    }
}

pub(crate) fn show_on_desktop(show: bool) {
    #[cfg(windows)]
    if let Err(err) = friday_platform_windows::show_on_desktop(show) {
        friday_core::log::Log::write(&format!("app: desktop shortcut not updated: {err}"));
    }
    #[cfg(not(windows))]
    let _ = show;
}

pub(crate) struct Host {
    screen: Arc<dyn Screen>,
    input: Arc<dyn Input>,
    desktop: Arc<dyn DesktopEnv>,
    field: Arc<dyn TextField>,
    talk_key: Arc<dyn TalkKey>,
    activity: Arc<dyn ActivitySource>,
}

impl std::fmt::Debug for Host {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Host").finish_non_exhaustive()
    }
}

impl Host {
    #[cfg_attr(
        windows,
        expect(
            clippy::unnecessary_wraps,
            reason = "Linux desktop detection and unsupported targets return Err"
        )
    )]
    pub(crate) fn connect() -> Result<Self, PlatformError> {
        #[cfg(target_os = "linux")]
        {
            let desktop = friday_platform_linux::Desktop::detect()?;
            Ok(Self {
                screen: Arc::from(desktop.screen()),
                input: Arc::from(desktop.input()),
                desktop: Arc::from(desktop.desktop_env()),
                field: Arc::new(desktop.text_field()),
                talk_key: Arc::new(desktop.talk_key()),
                activity: Arc::from(desktop.activity_source()),
            })
        }
        #[cfg(windows)]
        {
            Ok(Self {
                screen: Arc::new(friday_platform_windows::WindowsScreen),
                input: Arc::new(friday_platform_windows::WindowsInput),
                desktop: Arc::new(friday_platform_windows::WindowsDesktop),
                field: Arc::new(friday_platform_windows::WindowsField),
                talk_key: Arc::new(friday_platform_windows::WindowsTalkKey),
                activity: Arc::new(friday_platform_windows::WindowsActivity),
            })
        }
        #[cfg(not(any(target_os = "linux", windows)))]
        {
            Err(PlatformError::unsupported(
                "platform",
                "only Windows and Linux provide friday-platform implementations",
            ))
        }
    }

    pub(crate) fn screen(&self) -> &dyn Screen {
        &*self.screen
    }

    pub(crate) fn screen_arc(&self) -> Arc<dyn Screen> {
        Arc::clone(&self.screen)
    }

    pub(crate) fn input(&self) -> &dyn Input {
        &*self.input
    }

    pub(crate) fn input_arc(&self) -> Arc<dyn Input> {
        Arc::clone(&self.input)
    }

    pub(crate) fn desktop_arc(&self) -> Arc<dyn DesktopEnv> {
        Arc::clone(&self.desktop)
    }

    pub(crate) fn field_arc(&self) -> Arc<dyn TextField> {
        Arc::clone(&self.field)
    }

    pub(crate) fn talk_key_arc(&self) -> Arc<dyn TalkKey> {
        Arc::clone(&self.talk_key)
    }

    pub(crate) fn activity_arc(&self) -> Arc<dyn ActivitySource> {
        Arc::clone(&self.activity)
    }
}
