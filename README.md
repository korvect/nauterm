<p align="center">
  <img src="assets/icons/app_icon.png" width="112" alt="Nauterm application icon">
</p>

<h1 align="center">Nauterm</h1>

<p align="center">
  A desktop terminal, SSH, and SFTP client that keeps your data encrypted and under your control.
</p>

<p align="center">
  <a href="https://github.com/korvect/nauterm/releases"><img alt="GitHub release" src="https://img.shields.io/github/v/release/korvect/nauterm?display_name=tag&sort=semver"></a>
  <a href="LICENSE"><img alt="License: source-available" src="https://img.shields.io/badge/license-MIT%20with%20Commons%20Clause-blue"></a>
  <img alt="Platforms: macOS, Linux, Windows" src="https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-5c6ac4">
</p>

<p align="center">
  English · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.es.md">Español</a> · <a href="README.eo.md">Esperanto</a>
</p>

Nauterm puts local shells, remote connections, file transfer, port forwarding,
reusable commands, and encrypted sync in one desktop app. You choose where your
data lives: everything is encrypted on disk, and sync providers only ever see
ciphertext.

![Nauterm workspace](assets/screenshots/workspace.png)

> [!IMPORTANT]
> Nauterm is under active development. Releases in the `0.x` series may change
> configuration or storage formats, so read the release notes before upgrading
> a machine you depend on. The current focus is refining existing features
> rather than adding new ones.

## Two clients, one core

Nauterm ships as two desktop clients with the same features and the same Rust
core. They differ only in their UI stack.

| Client | UI stack | Release name |
| --- | --- | --- |
| **Nauterm** | Flutter, calling the Rust core over FFI | `Nauterm X.Y.Z` |
| **Nauterm RS** | Native Rust with [GPUI](https://www.gpui.rs) | `Nauterm RS X.Y.Z` |

Each client keeps its own local database, settings, OS credentials, and
workspace state. Both use the same sync format, so you can point them at the
same sync target and Master Key to share hosts and other resources.

## Features

**Terminal and connections**

- Local shells plus SSH, Mosh, Telnet, and serial connections
- Tabs, split panes, and workspace-oriented navigation
- Adaptive predictive local echo for high-latency SSH
- Host key verification with a managed `known_hosts` file
- Passwords, private keys, certificates, FIDO2 security keys, reusable
  identities, proxies, and startup commands
- Post-quantum SSH: `mlkem768x25519` and `sntrup761x25519` key exchange, plus
  `MLDSA44-ED25519` and `MLDSA87-P384` hybrid keys compatible with OpenSSH 10.7
- Local, remote, and dynamic (SOCKS5) port forwarding
- Opens `ssh://`, `sftp://`, and `telnet://` links from other apps

**Files and everyday workflows**

- SFTP browser with concurrent, chunked, resumable transfers
- Edit remote files in your preferred local editor
- Import hosts from CSV, OpenSSH, PuTTY, MobaXterm, and SecureCRT
- Snippet packages scoped globally, per group, or per host
- Searchable shell history and optional encrypted terminal recording
- Light and dark terminal themes with custom fonts and colors

**Encrypted sync and backup**

- GitHub repositories and private Gists
- S3-compatible storage (Amazon S3, Cloudflare R2, Backblaze B2, Wasabi,
  DigitalOcean Spaces, MinIO, and others)
- WebDAV, Azure Blob Storage, Google Cloud Storage, Google Drive, OneDrive,
  and Dropbox
- Automatic sync, merge strategies, version history, and local backups taken
  before every sync

**Optional AI assistant (alpha)**

- OpenAI, Anthropic, Google Gemini, and Ollama protocols
- Conversations that understand the current terminal, plus command drafting
- Every generated command needs your review before it reaches a terminal
- Disabled until you configure a provider

> [!NOTE]
> In official builds, Google Drive and Google Cloud Storage share a Google
> OAuth project that is awaiting verification and is capped at 100 users. Once
> the cap is reached, new users cannot authorize either Google option until
> verification completes. Other providers are not affected.

<details>
<summary>More screenshots</summary>

![Hosts](assets/screenshots/hosts.png)
![Terminal](assets/screenshots/terminal.png)
![SFTP](assets/screenshots/sftp.png)

</details>

## Installation

| Platform | Architectures | Packages |
| --- | --- | --- |
| macOS | Apple Silicon, Intel | DMG, app ZIP |
| Linux | x86_64, arm64 | AppImage (in `.tar.gz`), DEB, RPM |
| Windows | x86_64, arm64 | Installer, portable ZIP |

Android, iOS, and web are not supported.

**Homebrew (macOS)**

```sh
brew install --cask korvect/nauterm/nauterm
```

Keep using `brew upgrade --cask nauterm` for updates so the installed version
stays in step with the cask.

**Manual download**

Download the package for your platform and client from
[GitHub Releases](https://github.com/korvect/nauterm/releases). Every release
includes `SHA256SUMS.txt` for verifying downloads. The AppImage is wrapped in a
`.tar.gz` so it keeps its executable bit; extract it before running.

**Updates**

macOS builds update through Sparkle. Windows and Linux builds find compatible
packages on GitHub Releases and verify them against the published checksums.

## Getting started

1. Create a local or remote host.
2. For SSH, enter the address, username, and an authentication method.
3. Check the server fingerprint before trusting a new host key.
4. Open a terminal, an SFTP session, or a port forward from the host.
5. Optionally, set up encrypted sync in **Settings → Sync & Backup**.

Mosh needs a compatible `mosh-server` on the remote host. Telnet is not
encrypted; use it only on trusted networks or through a secure tunnel.

### Connection links

Links such as `ssh://user@example.com:22`, `sftp://user@example.com/home/user`,
or `telnet://example.com:23` open a temporary session with the usual
authentication and host key checks. They work whether or not Nauterm is
already running.

- SFTP links may include a remote directory. Percent-encode spaces and other
  reserved characters.
- Passwords embedded in a link are ignored. Query strings and fragments are
  rejected.
- **Settings → General → Connection Links** shows whether Nauterm is the
  default handler for each scheme and lets you change it. On Windows this opens
  the system's default-apps settings.
- Scheme registration comes from the installer on Windows and from the desktop
  entry on Linux.

## Privacy and security

### How your data is protected

- The local SQLite database is encrypted with SQLCipher. Its random key is kept
  in macOS Keychain, Windows Credential Manager, or a Linux Secret Service.
- Connection and sync-provider credentials are stored inside that encrypted
  database.
- Terminal recordings are encrypted before they are written to disk.
- Sync data is encrypted with a random data key (Sync DEK). Your Master Key only
  wraps and unwraps that key and is never stored. Providers receive ciphertext
  only.

No design can protect a running, unlocked app from a compromised operating
system. Keep your OS, credential store, and servers patched.

When reporting bugs, never attach credentials, private keys, database files,
or raw terminal recordings.

### Usage analytics

Official builds send three startup events to PostHog to count first launches
and daily or weekly active installations:

- `first_open`, sent once with the first-launch time
- `$screen` and `app_started`, sent at every launch

Each event carries a random installation ID generated by Nauterm (one per
client, not tied to hardware or accounts), the OS, the app name, identifier,
version, and build number, and the event time. The `$app_namespace` property
tells the two clients apart.

Nauterm never sends hosts, usernames, terminal content, commands, files,
credentials, sync data, AI conversations, or logs. GeoIP enrichment is
disabled, so no location is derived from your IP address. Builds compiled
without `NAUTERM_POSTHOG_API_KEY` send nothing.

## Building from source

### Prerequisites

- Flutter `3.50.1` (Dart `3.14`)
- Rust `1.100.1` with `rustfmt` and `clippy` (pinned in `rust-toolchain.toml`)
- Zig `0.17.1`, for the pinned `libghostty-vt 1.0.2`
- Git, CMake, and the native desktop toolchain for your platform

On Linux, also install `pkg-config` and the D-Bus, GTK 3, udev, X11, and Xi
development headers:

```sh
sudo apt install pkg-config libdbus-1-dev libgtk-3-dev libudev-dev libx11-dev libxi-dev
```

Nauterm RS needs a few more packages on Linux; see
[its README](nauterm-rs/README.md#development).

### Run

```sh
git clone --recurse-submodules https://github.com/korvect/nauterm.git
cd nauterm
flutter pub get

make flutter-run   # Nauterm (Flutter)
make rs-run        # Nauterm RS
```

To keep a test profile apart from your real data, point the client at a
separate directory:

```sh
NAUTERM_DATA_DIR=/tmp/nauterm-test make flutter-run
NAUTERM_RS_DATA_DIR=/tmp/nauterm-rs-test make rs-run
```

Run `make help` for every target, including packaging and icon generation.
Optional build settings such as OAuth client IDs, along with the test commands
and release process, are described in [CONTRIBUTING.md](CONTRIBUTING.md).

### Repository layout

| Path | Contents |
| --- | --- |
| `lib/` | Flutter client: UI, settings, workspace, terminal, and FFI bindings |
| `nauterm-rs/` | Nauterm RS, the GPUI client ([README](nauterm-rs/README.md)) |
| `native/nauterm_core/` | Shared Rust core: storage, cryptography, terminal, SSH, serial, sync, and transfers |
| `assets/` | Translations, themes, icons, presets, and third-party notices |
| `macos/`, `linux/`, `windows/` | Flutter desktop runners and platform build integration |
| `scripts/` | Development, asset generation, packaging, and CI scripts |
| `third_party/` | Vendored sources and verified native artifacts |
| `test/`, `test_integration/` | Flutter unit and widget tests; cross-platform integration tests |

## Roadmap

- [ ] A unified capability registry, exposed over MCP to external agents and
  the built-in AI assistant

## Contributing

Bug reports and focused pull requests are welcome, especially ones that
improve correctness, usability, accessibility, performance, reliability,
security, platform support, translations, tests, or documentation.

New features are weighed carefully against their long-term maintenance cost,
and larger proposals may wait while existing features are stabilized. Please
search the [issue tracker](https://github.com/korvect/nauterm/issues) first and
read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## Acknowledgements

Nauterm builds on these excellent open-source projects:

- [alacritty_terminal](https://github.com/alacritty/alacritty) and
  [libghostty-vt](https://github.com/ghostty-org/ghostty) — terminal emulation
- [Russh](https://github.com/warp-tech/russh) and
  [russh-sftp](https://github.com/AspectUnk/russh-sftp) — SSH and SFTP in Rust
- [rusqlite](https://github.com/rusqlite/rusqlite) — SQLite and SQLCipher
- [keyring-rs](https://github.com/hwchen/keyring-rs) — OS credential storage
- [Apache OpenDAL](https://github.com/apache/opendal) — cloud storage access
- [GPUI](https://www.gpui.rs) — the UI framework behind Nauterm RS
- [NativeAPI](https://github.com/libnativeapi/nativeapi-flutter),
  [lucide_icons_flutter](https://github.com/vqh2602/lucide-flutter-main), and
  [flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus)
  — desktop integration, icons, and Markdown for Flutter

Many thanks to their maintainers and contributors.

## License

Nauterm is released under the
[MIT License with Commons Clause License Condition v1.0](LICENSE).

You may use, study, modify, and redistribute the source, but you may not sell a
product or service whose value comes substantially from Nauterm. This is a
**source-available license, not an OSI-approved open-source license**. Read the
full license before redistributing Nauterm or using it commercially.
