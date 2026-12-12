//! Explicit stable-release checks. Flutter assets never qualify as RS updates.
use anyhow::{Context, Result, ensure};
use semver::Version;
use serde::Deserialize;
use std::{cmp::Ordering, io::Read, path::Path, process::Command, time::Duration};
use url::Url;

const MAX_CHANNEL_BYTES: usize = 512 * 1024;
const MAX_RELEASE_BYTES: usize = 2 * 1024 * 1024;

#[derive(Clone)]
pub struct Repository(String);
impl Repository {
    pub fn configured() -> Result<Self> {
        let value = option_env!("NAUTERM_UPDATE_REPOSITORY").unwrap_or_default();
        ensure!(
            !value.trim().is_empty(),
            "Update checks are unavailable in this build."
        );
        Self::parse(value)
    }
    pub fn parse(value: &str) -> Result<Self> {
        let value = value.trim();
        let parts: Vec<_> = value.split('/').collect();
        ensure!(
            parts.len() == 2
                && parts.iter().all(|part| !part.is_empty()
                    && part.len() <= 100
                    && !matches!(*part, "." | "..")
                    && part
                        .bytes()
                        .all(|byte| byte.is_ascii_alphanumeric()
                            || matches!(byte, b'_' | b'-' | b'.'))),
            "The update repository setting is invalid."
        );
        Ok(Self(value.into()))
    }
    pub fn releases_url(&self) -> String {
        format!("https://github.com/{}/releases", self.0)
    }
    fn channel_url(&self) -> String {
        format!(
            "https://raw.githubusercontent.com/{}/nauterm-update-feeds/rs/latest.json",
            self.0
        )
    }
    fn release_api_url(&self, channel: Option<&ChannelRelease>) -> String {
        let base = format!("https://api.github.com/repos/{}/releases", self.0);
        match channel {
            Some(channel) => format!("{base}/tags/{}", channel.tag),
            None => format!("{base}/latest"),
        }
    }
    pub(super) fn download_url(&self, tag: &str, name: &str) -> String {
        format!(
            "https://github.com/{}/releases/download/{tag}/{name}",
            self.0
        )
    }
}
#[derive(Clone, Copy)]
pub struct Target {
    pub os: &'static str,
    pub arch: &'static str,
}
#[derive(Clone, Copy)]
enum LinuxInstallFormat {
    AppImage,
    Deb,
    Rpm,
}
impl LinuxInstallFormat {
    fn current() -> Self {
        if std::env::var_os("APPIMAGE").is_some() {
            return Self::AppImage;
        }

        let Ok(executable) = std::env::current_exe() else {
            return Self::AppImage;
        };
        if package_manager_owns("dpkg-query", "-S", &executable) {
            Self::Deb
        } else if package_manager_owns("rpm", "-qf", &executable) {
            Self::Rpm
        } else {
            Self::AppImage
        }
    }
}

fn package_manager_owns(command: &str, option: &str, executable: &Path) -> bool {
    Command::new(command)
        .arg(option)
        .arg(executable)
        .output()
        .is_ok_and(|result| result.status.success())
}

impl Target {
    pub fn current() -> Self {
        Self {
            os: std::env::consts::OS,
            arch: std::env::consts::ARCH,
        }
    }
    pub(super) fn asset_rank(self, version: &str, name: &str) -> Option<u8> {
        let arch = match self.arch {
            "aarch64" => "arm64",
            "x86_64" => "x86_64",
            _ => return None,
        };
        let names: Vec<String> = match self.os {
            "macos" => vec![
                format!("Nauterm-RS-{version}-macos-{arch}.dmg"),
                format!("Nauterm-RS-{version}-macos-{arch}.app.zip"),
            ],
            "windows" => vec![
                format!("Nauterm-RS-{version}-windows-{arch}-setup.exe"),
                format!("Nauterm-RS-{version}-windows-{arch}.zip"),
            ],
            "linux" => {
                let deb = if arch == "x86_64" { "amd64" } else { "arm64" };
                let rpm = if arch == "x86_64" {
                    "x86_64"
                } else {
                    "aarch64"
                };
                vec![
                    format!("Nauterm-RS-{version}-linux-{arch}.AppImage.tar.gz"),
                    format!("Nauterm-RS-{version}-linux-{arch}.AppImage"),
                    format!("nauterm-rs_{version}_{deb}.deb"),
                    format!("nauterm-rs-{version}-1.{rpm}.rpm"),
                ]
            }
            _ => return None,
        };
        names
            .iter()
            .position(|expected| expected == name)
            .map(|rank| rank as u8)
            .or_else(|| {
                if self.os != "linux" {
                    return None;
                }
                let build = name
                    .strip_prefix(&format!("nauterm-rs_{version}-"))
                    .and_then(|value| value.strip_suffix(&format!("_linux-{arch}.deb")))
                    .map(|value| (2, value))
                    .or_else(|| {
                        name.strip_prefix(&format!("nauterm-rs-{version}-"))
                            .and_then(|value| value.strip_suffix(&format!(".linux-{arch}.rpm")))
                            .map(|value| (3, value))
                    });
                build.and_then(|(rank, number)| {
                    (!number.is_empty()
                        && number.len() <= 5
                        && number.bytes().all(|byte| byte.is_ascii_digit())
                        && number.parse::<u16>().is_ok_and(|number| number > 0))
                    .then_some(rank)
                })
            })
    }

    fn asset_rank_for_install(
        self,
        version: &str,
        name: &str,
        install_format: LinuxInstallFormat,
    ) -> Option<u8> {
        let rank = self.asset_rank(version, name)?;
        if self.os != "linux" {
            return Some(rank);
        }

        match install_format {
            LinuxInstallFormat::AppImage if rank <= 1 => Some(rank),
            LinuxInstallFormat::Deb if rank == 2 => Some(0),
            LinuxInstallFormat::Rpm if rank == 3 => Some(0),
            _ => None,
        }
    }
}
#[derive(Clone)]
pub struct Asset {
    pub name: String,
    pub url: String,
    pub size: u64,
    pub(super) digest: Option<[u8; 32]>,
}
#[derive(Clone)]
pub struct Release {
    pub(super) repository: Repository,
    pub(super) tag: String,
    pub version: String,
    pub build: Option<u16>,
    pub url: String,
    pub notes: String,
    pub asset: Option<Asset>,
    pub checksums: Option<Asset>,
    pub(super) manifest_digest: Option<[u8; 32]>,
    pub newer: bool,
}

impl Release {
    pub fn can_download_in_app(&self) -> bool {
        self.manifest_digest.is_some() || self.checksums.is_some()
    }

    pub fn identifier(&self) -> String {
        match self.build {
            Some(build) => format!("{}+{build}", self.version),
            None => self.version.clone(),
        }
    }

    pub fn display_version(&self) -> String {
        match self.build {
            Some(build) => format!("{} ({build})", self.version),
            None => self.version.clone(),
        }
    }

    pub fn is_newer_than(&self, previous: &Self) -> bool {
        let (Ok(version), Ok(previous_version)) = (
            Version::parse(&self.version),
            Version::parse(&previous.version),
        ) else {
            return false;
        };
        compare_update_versions(&version, self.build, &previous_version, previous.build).is_gt()
    }
}

fn compare_update_versions(
    left_version: &Version,
    left_build: Option<u16>,
    right_version: &Version,
    right_build: Option<u16>,
) -> Ordering {
    left_version
        .cmp_precedence(right_version)
        .then_with(|| match (left_build, right_build) {
            (Some(left), Some(right)) => left.cmp(&right),
            _ => Ordering::Equal,
        })
}

#[derive(Deserialize)]
struct Payload {
    tag_name: String,
    html_url: String,
    #[serde(default)]
    body: Option<String>,
    draft: bool,
    prerelease: bool,
    assets: Vec<RemoteAsset>,
}
#[derive(Deserialize)]
struct RemoteAsset {
    name: String,
    browser_download_url: String,
    size: u64,
    state: String,
    #[serde(default)]
    digest: Option<String>,
}
#[derive(Deserialize)]
struct ChannelRelease {
    tag: String,
    version: String,
    build: Option<u16>,
    release_url: Option<String>,
    release_notes: Option<String>,
    #[serde(default, deserialize_with = "manifest_packages")]
    packages: Option<Vec<ManifestPackage>>,
}

#[derive(Deserialize)]
struct ManifestPackage {
    platform: String,
    arch: String,
    format: String,
    name: String,
    url: String,
    size: u64,
    sha256: String,
}

fn manifest_packages<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<Vec<ManifestPackage>>, D::Error> {
    Vec::deserialize(deserializer).map(Some)
}
impl ChannelRelease {
    fn decode(bytes: &[u8]) -> Result<Self> {
        ensure!(
            bytes.len() <= MAX_CHANNEL_BYTES,
            "The RS update channel is too large."
        );
        let channel: Self =
            serde_json::from_slice(bytes).context("The RS update channel is invalid.")?;
        ensure!(
            stable_rs_version(&channel.tag)?.to_string() == channel.version,
            "The RS update channel tag does not match its version."
        );
        ensure!(
            channel.build != Some(0),
            "The RS update channel build is invalid."
        );
        Ok(channel)
    }
    fn static_release(
        &self,
        repository: &Repository,
        current: &str,
        current_build: Option<u16>,
        target: Target,
        install_format: Option<LinuxInstallFormat>,
        packages: &[ManifestPackage],
    ) -> Result<Release> {
        ensure!(
            !packages.is_empty() && packages.len() <= 256,
            "The RS update package list is invalid."
        );
        let url = exact_url(
            self.release_url
                .as_deref()
                .context("Missing update release URL.")?,
            &format!("{}/tag/{}", repository.releases_url(), self.tag),
        )?;
        let notes = self
            .release_notes
            .as_deref()
            .context("Missing release notes.")?;
        let arch = if target.arch == "aarch64" {
            "arm64"
        } else {
            target.arch
        };
        let mut assets = Vec::new();
        for package in packages {
            if package.platform != target.os || package.arch != arch {
                continue;
            }
            let Some(rank) =
                update_asset_rank(target, &self.version, &package.name, install_format)
            else {
                continue;
            };
            let suffix = match package.format.as_str() {
                "dmg" => ".dmg",
                "app_zip" => ".app.zip",
                "exe" => "-setup.exe",
                "zip" => ".zip",
                "appimage" if package.name.ends_with(".AppImage") => ".AppImage",
                "appimage" => ".AppImage.tar.gz",
                "deb" => ".deb",
                "rpm" => ".rpm",
                _ => anyhow::bail!("The RS update package format is invalid."),
            };
            ensure!(
                package.name.ends_with(suffix)
                    && !(package.format == "zip" && package.name.ends_with(".app.zip"))
                    && (1..=super::download::MAX_PACKAGE).contains(&package.size),
                "The RS update package is invalid."
            );
            let url = exact_url(
                &package.url,
                &repository.download_url(&self.tag, &package.name),
            )?;
            assets.push((
                rank,
                Asset {
                    name: package.name.clone(),
                    url,
                    size: package.size,
                    digest: Some(super::download::digest(&package.sha256)?),
                },
            ));
        }
        let mut asset = select_package(assets)?;
        let manifest_digest = asset.as_mut().and_then(|asset| asset.digest.take());
        let version = stable_rs_version(&self.tag)?;
        let current = Version::parse(current)?;
        Ok(Release {
            repository: repository.clone(),
            tag: self.tag.clone(),
            version: self.version.clone(),
            build: self.build,
            url,
            notes: notes.chars().take(65536).collect(),
            asset,
            checksums: None,
            manifest_digest,
            newer: compare_update_versions(&version, self.build, &current, current_build).is_gt(),
        })
    }

    fn verify(&self, tag: &str, version: &str) -> Result<()> {
        ensure!(
            self.tag == tag && self.version == version,
            "The release does not match the RS update channel."
        );
        Ok(())
    }
}
pub(super) fn stable_rs_version(tag: &str) -> Result<Version> {
    let version = tag
        .strip_prefix("rs-v")
        .or_else(|| tag.strip_prefix('v'))
        .context("The update feed did not return a Nauterm RS release tag.")?;
    let version = Version::parse(version).context("Release version is invalid.")?;
    ensure!(
        version.pre.is_empty() && version.build.is_empty(),
        "The update feed did not return a stable version."
    );
    Ok(version)
}
fn exact_url(value: &str, expected: &str) -> Result<String> {
    let parsed = Url::parse(value)?;
    ensure!(
        parsed.as_str() == Url::parse(expected)?.as_str(),
        "Release metadata contains an unexpected link."
    );
    Ok(parsed.to_string())
}
#[cfg(test)]
pub fn decode(
    repository: &Repository,
    current: &str,
    target: Target,
    bytes: &[u8],
) -> Result<Release> {
    decode_with_install_format(repository, current, None, target, bytes, None, None)
}

fn decode_with_install_format(
    repository: &Repository,
    current: &str,
    current_build: Option<u16>,
    target: Target,
    bytes: &[u8],
    install_format: Option<LinuxInstallFormat>,
    channel: Option<&ChannelRelease>,
) -> Result<Release> {
    ensure!(
        bytes.len() <= MAX_RELEASE_BYTES,
        "Release information is too large."
    );
    let payload: Payload =
        serde_json::from_slice(bytes).context("Release information is invalid.")?;
    ensure!(
        !payload.draft && !payload.prerelease,
        "The update feed did not return a stable release."
    );
    let version = stable_rs_version(&payload.tag_name)?;
    let current = Version::parse(current)?;
    let url = exact_url(
        &payload.html_url,
        &format!("{}/tag/{}", repository.releases_url(), payload.tag_name),
    )?;
    ensure!(
        payload.assets.len() <= 256,
        "Release information contains too many packages."
    );
    let version_label = version.to_string();
    let build = if let Some(channel) = channel {
        channel.verify(&payload.tag_name, &version_label)?;
        channel.build
    } else {
        None
    };
    let mut assets = Vec::new();
    let mut checksums = None;
    for asset in payload.assets {
        let rank = update_asset_rank(target, &version_label, &asset.name, install_format);
        let manifest = asset.name == "SHA256SUMS.txt";
        if rank.is_none() && !manifest {
            continue;
        }
        ensure!(
            asset.state == "uploaded" && asset.size > 0,
            "The Nauterm RS package is not ready."
        );
        let url = exact_url(
            &asset.browser_download_url,
            &format!(
                "https://github.com/{}/releases/download/{}/{}",
                repository.0, payload.tag_name, asset.name
            ),
        )?;
        let digest = asset
            .digest
            .as_deref()
            .map(|value| {
                super::download::digest(
                    value
                        .strip_prefix("sha256:")
                        .context("Release metadata contains an unsupported digest.")?,
                )
            })
            .transpose()?;
        let asset = Asset {
            name: asset.name,
            url,
            size: asset.size,
            digest,
        };
        if manifest {
            ensure!(
                checksums.replace(asset).is_none(),
                "Release information contains duplicate checksum files."
            );
        } else if let Some(rank) = rank {
            assets.push((rank, asset));
        }
    }
    Ok(Release {
        repository: repository.clone(),
        tag: payload.tag_name,
        version: version_label,
        build,
        url,
        notes: payload
            .body
            .unwrap_or_default()
            .chars()
            .take(65536)
            .collect(),
        asset: select_package(assets)?,
        checksums,
        manifest_digest: None,
        newer: compare_update_versions(&version, build, &current, current_build).is_gt(),
    })
}
fn update_asset_rank(
    target: Target,
    version: &str,
    name: &str,
    install_format: Option<LinuxInstallFormat>,
) -> Option<u8> {
    #[cfg(target_os = "macos")]
    if target.os == "macos" && crate::sparkle::configuration().is_ok() {
        // Sparkle's signed enclosure is the app archive, not the disk image.
        return target
            .asset_rank(version, name)
            .map(|_| u8::from(!name.ends_with(".app.zip")));
    }
    match install_format {
        Some(format) => target.asset_rank_for_install(version, name, format),
        None => target.asset_rank(version, name),
    }
}

fn select_package(mut assets: Vec<(u8, Asset)>) -> Result<Option<Asset>> {
    assets.sort_by_key(|(rank, _)| *rank);
    ensure!(
        assets.windows(2).all(|pair| pair[0].0 != pair[1].0),
        "Release information contains duplicate packages."
    );
    Ok(assets.into_iter().next().map(|(_, asset)| asset))
}

pub fn check(
    repository: Repository,
    current: &str,
    current_build: Option<u16>,
    target: Target,
) -> Result<Release> {
    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(20))
        .connect_timeout(Duration::from_secs(8))
        .redirect(reqwest::redirect::Policy::none())
        .user_agent(format!("Nauterm-RS/{current}"))
        .build()?;
    let response = send(client.get(repository.channel_url()))?;
    let channel = if response.status() == reqwest::StatusCode::NOT_FOUND {
        // Repositories that predate independent publishing may only have the
        // shared GitHub release feed.
        None
    } else {
        let bytes = response_body(response, MAX_CHANNEL_BYTES)?;
        Some(ChannelRelease::decode(&bytes)?)
    };
    let install_format = (target.os == "linux").then(LinuxInstallFormat::current);
    if let Some(channel) = &channel
        && let Some(packages) = &channel.packages
    {
        return channel.static_release(
            &repository,
            current,
            current_build,
            target,
            install_format,
            packages,
        );
    }
    let request = client
        .get(repository.release_api_url(channel.as_ref()))
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28");
    let bytes = response_body(send(request)?, MAX_RELEASE_BYTES)?;
    decode_with_install_format(
        &repository,
        current,
        current_build,
        target,
        &bytes,
        install_format,
        channel.as_ref(),
    )
}
fn send(request: reqwest::blocking::RequestBuilder) -> Result<reqwest::blocking::Response> {
    request.send().map_err(|error| {
        anyhow::anyhow!(if error.is_timeout() {
            "Update check timed out. Try again."
        } else {
            "Could not check for updates. Check your connection and try again."
        })
    })
}
fn response_body(response: reqwest::blocking::Response, limit: usize) -> Result<Vec<u8>> {
    ensure!(
        response.status().is_success(),
        "Update check failed (HTTP {}). Try again later.",
        response.status().as_u16()
    );
    let mut bytes = Vec::new();
    response
        .take(limit as u64 + 1)
        .read_to_end(&mut bytes)
        .context("Could not read release information.")?;
    Ok(bytes)
}
#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    fn payload(name: &str) -> serde_json::Value {
        tagged_payload("v0.4.0", name)
    }
    fn tagged_payload(tag: &str, name: &str) -> serde_json::Value {
        json!({"tag_name":tag,"html_url":format!("https://github.com/example/nauterm/releases/tag/{tag}"), "body":"Synthetic notes", "draft":false,"prerelease":false,
            "assets":[{"name":name,"browser_download_url":format!("https://github.com/example/nauterm/releases/download/{tag}/{name}"),"size":1,"state":"uploaded"}]})
    }
    #[test]
    fn rejects_invalid_channel_tags_and_versions() -> Result<()> {
        for (tag, version) in [
            ("flutter-v0.4.2", "0.4.2"),
            ("rust-v0.4.2", "0.4.2"),
            ("0.4.2", "0.4.2"),
            ("rs-v0.4.2-pre", "0.4.2-pre"),
            ("v0.4.2+build", "0.4.2+build"),
            ("v0.4.2/../latest", "0.4.2"),
            ("rs-v0.4.2", "0.4.3"),
        ] {
            assert!(
                ChannelRelease::decode(&serde_json::to_vec(&json!({"tag":tag,"version":version}))?)
                    .is_err(),
                "{tag} {version}"
            );
        }
        assert!(ChannelRelease::decode(&[b' '; MAX_CHANNEL_BYTES + 1]).is_err());
        Ok(())
    }
    #[test]
    fn compares_the_build_only_when_versions_match() -> Result<()> {
        let repository = Repository::parse("example/nauterm")?;
        let target = Target {
            os: "macos",
            arch: "aarch64",
        };
        let name = "Nauterm-RS-0.4.0-macos-arm64.dmg";
        let bytes = serde_json::to_vec(&payload(name))?;
        for (installed, installed_build, build, newer) in [
            ("0.4.0", Some(1), Some(98), true),
            ("0.4.0", Some(98), Some(98), false),
            ("0.4.0", Some(99), Some(98), false),
            ("0.4.1", Some(1), Some(98), false),
            ("0.3.9", Some(98), Some(1), true),
            ("0.4.0", None, Some(98), false),
            ("0.4.0", Some(1), None, false),
            ("0.3.9", Some(98), None, true),
        ] {
            let channel = ChannelRelease {
                tag: "v0.4.0".into(),
                version: "0.4.0".into(),
                build,
                release_url: None,
                release_notes: None,
                packages: None,
            };
            let release = decode_with_install_format(
                &repository,
                installed,
                installed_build,
                target,
                &bytes,
                None,
                Some(&channel),
            )?;
            assert_eq!(
                release.newer, newer,
                "installed {installed}+{installed_build:?}, channel {build:?}"
            );
            assert_eq!(release.build, build);
        }
        Ok(())
    }

    #[test]
    fn rejects_invalid_channel_builds() -> Result<()> {
        for invalid in [json!(0), json!(-1), json!(65536), json!(1.5), json!("98")] {
            let bytes = serde_json::to_vec(&json!({
                "tag": "v0.4.0",
                "version": "0.4.0",
                "build": invalid,
            }))?;
            assert!(ChannelRelease::decode(&bytes).is_err(), "{invalid}");
        }
        Ok(())
    }

    #[test]
    fn static_manifest_selects_the_installed_format_and_pins_its_digest() -> Result<()> {
        let repository = Repository::parse("example/nauterm")?;
        let tag = "rs-v0.4.2";
        let digest = "a".repeat(64);
        let deb = "nauterm-rs_0.4.2-98_linux-arm64.deb";
        let bytes = serde_json::to_vec(&json!({
            "tag": tag,
            "version": "0.4.2",
            "build": 98,
            "release_url": "https://github.com/example/nauterm/releases/tag/rs-v0.4.2",
            "release_notes": "Release notes from the manifest",
            "packages": [
                {
                    "platform": "linux",
                    "arch": "arm64",
                    "format": "appimage",
                    "name": "Nauterm-RS-0.4.2-linux-arm64.AppImage.tar.gz",
                    "url": repository.download_url(tag, "Nauterm-RS-0.4.2-linux-arm64.AppImage.tar.gz"),
                    "size": 9,
                    "sha256": digest,
                },
                {
                    "platform": "linux",
                    "arch": "arm64",
                    "format": "deb",
                    "name": deb,
                    "url": repository.download_url(tag, deb),
                    "size": 11,
                    "sha256": digest,
                },
            ],
        }))?;

        let mut channel = ChannelRelease::decode(&bytes)?;
        let target = Target {
            os: "linux",
            arch: "aarch64",
        };
        let release = channel.static_release(
            &repository,
            "0.4.2",
            Some(1),
            target,
            Some(LinuxInstallFormat::Deb),
            channel.packages.as_deref().unwrap(),
        )?;
        assert!(release.newer);
        assert!(release.can_download_in_app());
        assert_eq!(release.notes, "Release notes from the manifest");
        assert_eq!(release.asset.as_ref().unwrap().name, deb);
        assert_eq!(release.manifest_digest, Some([0xaa; 32]));
        assert!(release.checksums.is_none());

        channel.packages.as_mut().unwrap()[1].url = "https://other.invalid/package".into();
        assert!(
            channel
                .static_release(
                    &repository,
                    "0.4.2",
                    Some(1),
                    target,
                    Some(LinuxInstallFormat::Deb),
                    channel.packages.as_deref().unwrap(),
                )
                .is_err()
        );
        Ok(())
    }

    #[test]
    fn checks_never_offer_flutter_or_another_architecture_as_rs_updates() -> Result<()> {
        let repository = Repository::parse("example/nauterm")?;
        let target = Target {
            os: "macos",
            arch: "aarch64",
        };
        for name in [
            "Nauterm-0.4.0-macos-arm64.dmg",
            "Nauterm-RS-0.4.0-macos-x86_64.dmg",
        ] {
            assert!(
                decode(
                    &repository,
                    "0.3.9",
                    target,
                    &serde_json::to_vec(&payload(name))?
                )?
                .asset
                .is_none()
            );
        }
        let release = decode(
            &repository,
            "0.3.9",
            target,
            &serde_json::to_vec(&payload("Nauterm-RS-0.4.0-macos-arm64.dmg"))?,
        )?;
        assert!(release.newer);
        assert!(release.asset.is_some());
        Ok(())
    }
    #[test]
    fn stable_versions_and_download_destinations_are_bound_to_the_configured_repository()
    -> Result<()> {
        let repository = Repository::parse("example/nauterm")?;
        let target = Target {
            os: "windows",
            arch: "x86_64",
        };
        let source = payload("Nauterm-RS-0.4.0-windows-x86_64-setup.exe");
        let mut malformed = source.clone();
        malformed["assets"][0]["browser_download_url"] = json!("https://other.invalid/installer");
        assert!(
            decode(
                &repository,
                "0.3.9",
                target,
                &serde_json::to_vec(&malformed)?
            )
            .is_err()
        );
        malformed = source.clone();
        malformed["draft"] = json!(true);
        assert!(
            decode(
                &repository,
                "0.3.9",
                target,
                &serde_json::to_vec(&malformed)?
            )
            .is_err()
        );
        assert!(!decode(&repository, "1.0.0", target, &serde_json::to_vec(&source)?)?.newer);
        for repository in [
            "",
            "https://github.com/example/nauterm",
            "example/../nauterm",
            "example/nauterm?token=secret",
        ] {
            assert!(Repository::parse(repository).is_err());
        }
        Ok(())
    }
    #[test]
    fn supported_targets_use_rs_artifact_names_and_ignore_build_metadata_in_precedence()
    -> Result<()> {
        let repository = Repository::parse("example/nauterm")?;
        for (os, arch, name) in [
            ("macos", "aarch64", "Nauterm-RS-0.4.0-macos-arm64.app.zip"),
            ("macos", "x86_64", "Nauterm-RS-0.4.0-macos-x86_64.dmg"),
            (
                "windows",
                "aarch64",
                "Nauterm-RS-0.4.0-windows-arm64-setup.exe",
            ),
            ("windows", "x86_64", "Nauterm-RS-0.4.0-windows-x86_64.zip"),
            ("linux", "aarch64", "nauterm-rs_0.4.0_arm64.deb"),
            ("linux", "aarch64", "nauterm-rs_0.4.0-72_linux-arm64.deb"),
            ("linux", "x86_64", "nauterm-rs-0.4.0-72.linux-x86_64.rpm"),
            ("linux", "x86_64", "nauterm-rs-0.4.0-1.x86_64.rpm"),
        ] {
            let release = decode(
                &repository,
                "0.4.0+local",
                Target { os, arch },
                &serde_json::to_vec(&payload(name))?,
            )?;
            assert!(release.asset.is_some(), "{name}");
            assert!(!release.newer);
        }
        Ok(())
    }
}
