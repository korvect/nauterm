//! Application metadata is embedded; entering About performs no network IO.
pub mod download;
pub mod licenses;
pub mod releases;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub enum UpdateMode {
    #[default]
    Check,
    Download,
    InstallOnQuit,
    Manual,
}

impl UpdateMode {
    pub const ALL: [Self; 4] = [
        Self::Check,
        Self::Download,
        Self::InstallOnQuit,
        Self::Manual,
    ];

    pub fn downloads_automatically(self) -> bool {
        matches!(self, Self::Download | Self::InstallOnQuit)
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Check => "settings.update.automatic.check",
            Self::InstallOnQuit => "settings.update.automatic.installOnQuit",
            Self::Download => "settings.update.automatic.download",
            Self::Manual => "settings.update.automatic.manual",
        }
    }
}

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
pub const BUILD: &str = env!("NAUTERM_RS_BUILD_NUMBER");
pub const PACKAGE: &str = "com.korvect.nauterm.rs";
pub const SOURCE_LICENSE: &str = include_str!("../../LICENSE");
pub fn platform() -> String {
    let os = match std::env::consts::OS {
        "macos" => "macOS",
        "windows" => "Windows",
        "linux" => "Linux",
        other => other,
    };
    format!("{os} · {}", std::env::consts::ARCH)
}

#[cfg(test)]
mod tests {
    use super::UpdateMode;

    #[test]
    fn update_preferences_match_flutter_and_keep_installation_opt_in() {
        assert_eq!(UpdateMode::default(), UpdateMode::Check);
        for (mode, value, downloads) in [
            (UpdateMode::Check, "check", false),
            (UpdateMode::Download, "download", true),
            (UpdateMode::InstallOnQuit, "installOnQuit", true),
            (UpdateMode::Manual, "manual", false),
        ] {
            assert_eq!(serde_json::to_value(mode).unwrap(), value);
            assert_eq!(mode.downloads_automatically(), downloads);
            assert_eq!(mode.label(), format!("settings.update.automatic.{value}"));
        }
    }
}
