use std::path::{Path, PathBuf};

pub const APP_NAME: &str = "Friday";
pub const PUBLISHER: &str = "AGROINTEL AS";
pub const APP_EXE_NAME: &str = "friday.exe";
pub const SETUP_EXE_NAME: &str = "FridaySetup.exe";
pub const ICON_FILE_NAME: &str = "friday.ico";
pub const SHORTCUT_FILE_NAME: &str = "Friday.lnk";
pub const APP_USER_MODEL_ID: &str = "com.kristianvastveit.friday";

pub const UNINSTALL_REG_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Uninstall\Friday";
pub const RUN_REG_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
pub const RUN_VALUE_NAME: &str = "Friday";
pub const URL_PROTOCOL_KEY: &str = r"Software\Classes\friday";
pub const URL_PROTOCOL_ICON_KEY: &str = r"Software\Classes\friday\DefaultIcon";
pub const URL_PROTOCOL_CMD_KEY: &str = r"Software\Classes\friday\shell\open\command";

pub const WEBVIEW2_CLIENT_GUID: &str = "{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";
pub const WEBVIEW2_HKLM_WOW64: &str =
    r"SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";
pub const WEBVIEW2_HKLM_NATIVE: &str =
    r"SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";
pub const WEBVIEW2_HKCU: &str =
    r"Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InstallLayout {
    pub install_dir: PathBuf,
    pub app_exe: PathBuf,
    pub setup_exe: PathBuf,
    pub icon_file: PathBuf,
    pub start_menu_shortcut: PathBuf,
    pub data_dir: PathBuf,
    pub settings_file: PathBuf,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RegistryValues {
    pub display_name: &'static str,
    pub publisher: &'static str,
    pub display_version: String,
    pub install_location: String,
    pub display_icon: String,
    pub uninstall_string: String,
    pub quiet_uninstall_string: String,
    pub run_command: String,
    pub protocol_command: String,
    pub estimated_size_kb: u32,
}

impl InstallLayout {
    pub fn from_roots(local_app_data: &Path, roaming_app_data: &Path) -> Self {
        let install_dir = local_app_data.join("Programs").join(APP_NAME);
        let app_exe = install_dir.join(APP_EXE_NAME);
        let setup_exe = install_dir.join(SETUP_EXE_NAME);
        let icon_file = install_dir.join(ICON_FILE_NAME);
        let start_menu_shortcut = roaming_app_data
            .join("Microsoft")
            .join("Windows")
            .join("Start Menu")
            .join("Programs")
            .join(SHORTCUT_FILE_NAME);
        let data_dir = roaming_app_data.join(APP_NAME);
        let settings_file = data_dir.join("settings.json");

        Self {
            install_dir,
            app_exe,
            setup_exe,
            icon_file,
            start_menu_shortcut,
            data_dir,
            settings_file,
        }
    }

    pub fn registry_values(&self, version: &str, total_bytes: u64) -> RegistryValues {
        let install_location = self.install_dir.to_string_lossy().into_owned();
        let display_icon = self.icon_file.to_string_lossy().into_owned();
        let setup_path = self.setup_exe.to_string_lossy();
        let app_path = self.app_exe.to_string_lossy();

        let kb = total_bytes.div_ceil(1024).max(1);
        let estimated_size_kb = u32::try_from(kb).unwrap_or(u32::MAX);

        RegistryValues {
            display_name: APP_NAME,
            publisher: PUBLISHER,
            display_version: version.to_owned(),
            install_location,
            display_icon,
            uninstall_string: format!("\"{setup_path}\" /uninstall"),
            quiet_uninstall_string: format!("\"{setup_path}\" /uninstall /S"),
            run_command: format!("\"{app_path}\""),
            protocol_command: format!("\"{app_path}\" \"%1\""),
            estimated_size_kb,
        }
    }
}

pub fn parse_launch_at_login(settings_json: &str) -> bool {
    let compact: String = settings_json
        .chars()
        .filter(|ch| !ch.is_whitespace())
        .collect();
    if let Some(rest) = compact.split("\"launchAtLogin\":").nth(1) {
        if rest.starts_with("false") {
            return false;
        }
        if rest.starts_with("true") {
            return true;
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layout_builds_per_user_paths_and_registry_commands() {
        let local = Path::new(r"C:\Users\friday-qa\AppData\Local");
        let roaming = Path::new(r"C:\Users\friday-qa\AppData\Roaming");
        let layout = InstallLayout::from_roots(local, roaming);

        assert_eq!(
            layout.install_dir,
            PathBuf::from(r"C:\Users\friday-qa\AppData\Local")
                .join("Programs")
                .join("Friday")
        );
        assert_eq!(layout.app_exe, layout.install_dir.join("friday.exe"));
        assert_eq!(layout.setup_exe, layout.install_dir.join("FridaySetup.exe"));
        assert_eq!(layout.data_dir, roaming.join("Friday"));
        assert_eq!(
            layout.start_menu_shortcut,
            roaming
                .join("Microsoft")
                .join("Windows")
                .join("Start Menu")
                .join("Programs")
                .join("Friday.lnk")
        );

        let reg = layout.registry_values("0.1.0", 2_500_000);
        assert_eq!(reg.display_name, "Friday");
        assert_eq!(reg.publisher, "AGROINTEL AS");
        assert_eq!(reg.display_version, "0.1.0");
        assert_eq!(reg.estimated_size_kb, 2442);
        assert!(
            reg.uninstall_string
                .ends_with("FridaySetup.exe\" /uninstall")
        );
        assert!(
            reg.quiet_uninstall_string
                .ends_with("FridaySetup.exe\" /uninstall /S")
        );
        assert!(reg.run_command.ends_with("friday.exe\""));
        assert!(reg.protocol_command.ends_with("friday.exe\" \"%1\""));
    }

    #[test]
    fn launch_at_login_defaults_true_and_respects_false() {
        assert!(parse_launch_at_login("{}"));
        assert!(parse_launch_at_login(r#"{"launchAtLogin": true}"#));
        assert!(!parse_launch_at_login(r#"{"launchAtLogin": false}"#));
    }
}
