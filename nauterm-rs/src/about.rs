//! Application metadata is embedded; entering About performs no network IO.
pub mod download;
pub mod licenses;
pub mod releases;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "snake_case")]
pub enum UpdateMode {
    #[default]
    Check,
    Download,
    Manual,
}

impl UpdateMode {
    pub const ALL: [Self; 3] = [Self::Check, Self::Download, Self::Manual];

    pub fn label(self) -> &'static str {
        match self {
            Self::Check => "settings.update.automatic.check",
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
