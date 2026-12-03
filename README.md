<p align="center">
  <img src="assets/icons/app_icon.png" width="112" alt="Nauterm application icon">
</p>

<h1 align="center">Nauterm</h1>

<p align="center">
  A cross-platform terminal and SSH client with SFTP file transfer.
</p>

<p align="center">
  <a href="https://github.com/korvect/nauterm/releases"><img alt="GitHub release" src="https://img.shields.io/github/v/release/korvect/nauterm?display_name=tag&sort=semver"></a>
  <a href="https://github.com/korvect/nauterm/actions/workflows/quality-gates.yml"></a>
  <a href="LICENSE"><img alt="License: source-available" src="https://img.shields.io/badge/license-MIT%20with%20Commons%20Clause-blue"></a>
  <img alt="Platforms: macOS, Linux, Windows" src="https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-5c6ac4">
</p>

<p align="center">
  English · <a href="README.zh-CN.md">简体中文</a>
</p>

Nauterm brings local terminals, remote connections, file transfer, port
forwarding, reusable commands, and encrypted synchronization into one desktop
app. It ships as two clients that differ in tech stack: one built with Flutter
(backed by Rust services) and one built natively with Rust and GPUI;

Nauterm is an independent project for developers who want control over their
connections, local data, and sync providers, with a clear view of how their
data is stored and used.

> [!IMPORTANT]
> Nauterm is under active development. The `0.x` series may introduce breaking
> configuration or storage changes. Review the release notes before upgrading
> an important workstation. The current roadmap prioritizes improving existing
> functionality. New features will be added cautiously, with particular
> attention to their user value, maintenance cost, and impact on complexity.

## Highlights

### Terminal and connections

- Local shell sessions and saved remote hosts
- SSH, Mosh, Telnet, and serial connections
- Saved serial hosts with device path, baud rate, framing, and flow control settings
- Multiple terminal tabs, split panes, and workspace-oriented navigation
- Adaptive local predictive echo for high-latency SSH connections
- SSH host key verification and a managed `known_hosts` file
- Password, private key, certificate, identity, proxy, and startup command
  configuration
- Local, remote, and dynamic SOCKS5 port forwarding
- Open `ssh://`, `sftp://`, and `telnet://` connection links from other applications

Connection links open temporary sessions using Nauterm's normal authentication
and host key checks. For example, `ssh://user@example.com:22`,
`sftp://user@example.com/home/user`, or `telnet://example.com:23`.
SFTP links can include a remote directory; percent-encode spaces and other
reserved characters. Passwords in user information are discarded; authentication
uses the normal connection flow. Query parameters and fragments are not accepted.
Links work on launch and while Nauterm is running. Settings → General →
Connection Links shows the current default-handler status for each scheme.
Click its status to set Nauterm as the default application; on Windows this opens
the system's default application settings. Windows registration is provided by
the installer; Linux registration is provided by the installed desktop entry.

### Files and workflows

- Integrated SFTP browser with concurrent, chunked, resumable transfers
- Open selected remote files in a configured local editor
- Import hosts from CSV, OpenSSH, PuTTY, MobaXterm, and SecureCRT
- Global, group, and host-scoped snippet packages
- Searchable shell history and optional encrypted terminal recording
- Configurable retention and storage limits for recorded sessions
- Built-in light and dark terminal themes with custom font and color controls

### Encrypted sync and backup

- GitHub repositories and private GitHub Gists
- S3-compatible object storage, such as Cloudflare R2, Backblaze B2,
  Wasabi, DigitalOcean Spaces, and self-hosted services
- WebDAV, Azure Blob Storage, Google Cloud Storage, Google Drive, OneDrive,
  and Dropbox
- Automatic synchronization, merge strategies, version history, and local
  pre-sync backups
- A user-supplied Master Key wraps the random Sync DEK; the Master Key itself
  is not persisted

> [!NOTE]
> Google Drive and Google Cloud Storage in official builds currently share a
> Google OAuth project that is pending verification and is limited to 100 OAuth
> users. After this limit is reached, new users cannot authorize either Google
> sync option until verification is completed. Other sync providers are not
> affected.

### Optional AI assistance

- Native OpenAI, Anthropic, Google Gemini, and Ollama protocol support
- Terminal-aware conversations and command drafting
- Explicit review before a generated command is sent to a terminal

The AI functionality is an alpha feature and is disabled until a provider is
configured by the user.

## Screenshots

![Nauterm](assets/screenshots/hosts.png)
![Nauterm](assets/screenshots/terminal.png)
![Nauterm](assets/screenshots/sftp.png)
![Nauterm](assets/screenshots/workspace.png)

## Platform support

| Platform | Architectures | Release formats |
| --- | --- | --- |
| macOS | Apple Silicon, Intel | DMG, application ZIP |
| Linux | x86_64, arm64 | AppImage (`.tar.gz`), DEB, RPM |
| Windows | x86_64, arm64 | Inno Setup installer, portable ZIP |

Nauterm is currently a desktop application. Android, iOS, and web builds are
not supported.

## Roadmap

- [ ] Rust edition of Nauterm
- [ ] Unified Capability Registry exposed via MCP to external agents and the built-in AI assistant

## Installation

### macOS (Homebrew)

```sh
brew install --cask korvect/nauterm/nauterm
```

Or add the tap first:

```sh
brew tap korvect/nauterm
brew install --cask nauterm
```

Upgrade and remove the cask with `brew upgrade --cask nauterm` and
`brew uninstall --cask nauterm`. Keep using Homebrew for upgrades when Nauterm
was installed this way, so the installed version stays consistent with the
cask.

### Manual download

Download the package for your platform from the
[GitHub Releases page](https://github.com/korvect/nauterm/releases). Choose
the Nauterm package for Flutter or the Nauterm RS package for Rust.
Every tagged release includes a `SHA256SUMS.txt` file for verifying downloaded
artifacts.

The AppImage is distributed inside a `.tar.gz` archive so its executable
permission survives download. Extract the archive before running the AppImage.

On macOS, Nauterm can update through Sparkle. Windows and Linux builds can
discover compatible packages from GitHub Releases and verify downloads against
the published checksum manifest.

## Getting started

1. Open Nauterm and create a local or remote host.
2. For SSH, provide the address, username, and an authentication method.
3. Review the server fingerprint before saving a new host key.
4. Open a terminal, SFTP session, or port forward from the saved host.
5. Optionally configure encrypted sync under **Settings → Sync & Backup**.

Mosh requires a compatible `mosh-server` on the remote host. Telnet does not
encrypt network traffic and should only be used on a trusted network or through
another secure transport.

## Security model

Nauterm is designed so that stored credentials and synchronized data are not
kept as plaintext:

- The local SQLite database is encrypted with SQLCipher.
- Its random database key is stored in macOS Keychain, Windows Credential
  Manager, or a Linux Secret Service implementation.
- Connection and cloud-provider credentials live inside the encrypted
  database.
- Optional terminal captures are encrypted before being written to disk.
- Sync providers receive an encrypted payload. A random Sync DEK encrypts the
  data, and the user's Master Key is used only to wrap or unwrap that DEK.

No security model can protect a running, unlocked process from a compromised
operating system. Keep the operating system, credential store, and remote
servers secured and up to date.

Please do not include credentials, private keys, database files, or raw
terminal captures in public bug reports.

## Minimal usage analytics

Official Flutter and Rust builds send a small set of startup events to the
same PostHog project to measure first launches and daily or weekly active
installations. Use the `$app_namespace` event property to compare the two clients.

- `first_open` is sent once, with the first-launch timestamp.
- `$screen` and `app_started` are sent when Nauterm starts.
- Events include a random, persistent Nauterm installation identifier, the
  operating system, application name and identifier, version, build number,
  and event timestamp. Each client has its own installation identifier.

The installation identifier is generated by Nauterm and is not a hardware
identifier, account name, or email address. Nauterm does not send host
addresses, usernames, terminal content, commands, files, credentials, sync
payloads, AI conversations, or application logs as analytics. PostHog GeoIP
enrichment is disabled, so city, coordinates, postal code, and timezone are
not derived from the request IP. Builds without `NAUTERM_POSTHOG_API_KEY` do
not send these events.

## Building from source

### Prerequisites

- Flutter `3.50.1` (Dart `3.14`)
- Rust `1.100.1` with `rustfmt` and `clippy`
- Zig `0.17.1` for the pinned `libghostty-vt 1.0.2` build
- Git, CMake, and the native desktop toolchain for the target platform
- Platform dependencies required by Flutter desktop

Linux development additionally requires `pkg-config` and the D-Bus, GTK 3,
udev, X11, and Xi development headers (also required for Flutter tests):

```sh
sudo apt install pkg-config libdbus-1-dev libgtk-3-dev libudev-dev libx11-dev libxi-dev
```

Clone the repository and resolve Flutter dependencies:

```sh
git clone --recurse-submodules https://github.com/korvect/nauterm.git
cd nauterm
flutter pub get
```

Launch Flutter from the repository root. The run target selects the bundled
Mosh library for the current platform. Set `NAUTERM_MOSH_LIB_DIR` to use a
different prebuilt library.

```sh
make flutter-run
```

For an isolated test profile, set `NAUTERM_DATA_DIR`. The database, configuration,
workspace state, logs, and other application files use that directory:

```sh
NAUTERM_DATA_DIR=/tmp/nauterm-test make flutter-run
```

### Local build configuration

Optional compile-time configuration can be placed in the ignored
`.env.build.local` file using unquoted `NAME=value` lines:

```dotenv
NAUTERM_UPDATE_REPOSITORY=korvect/nauterm
NAUTERM_GITHUB_CLIENT_ID=
NAUTERM_GOOGLE_CLIENT_ID=
NAUTERM_GOOGLE_CLIENT_SECRET=
NAUTERM_ONEDRIVE_CLIENT_ID=
NAUTERM_DROPBOX_CLIENT_ID=
NAUTERM_POSTHOG_API_KEY=
NAUTERM_POSTHOG_HOST=
```

| Variable | Purpose |
| --- | --- |
| `NAUTERM_UPDATE_REPOSITORY` | GitHub repository used for application updates |
| `NAUTERM_GITHUB_CLIENT_ID` | GitHub Device Flow client for Gist sync |
| `NAUTERM_GOOGLE_CLIENT_ID` | Desktop OAuth client shared by Google Drive and Google Cloud Storage |
| `NAUTERM_GOOGLE_CLIENT_SECRET` | Optional Google OAuth secret for clients that require one |
| `NAUTERM_ONEDRIVE_CLIENT_ID` | OneDrive OAuth application client |
| `NAUTERM_DROPBOX_CLIENT_ID` | Dropbox OAuth application client |
| `NAUTERM_POSTHOG_API_KEY` | Optional PostHog project API key; analytics remain disabled when empty. Events are sent via the PostHog capture REST API, so macOS, Windows, and Linux are all supported |
| `NAUTERM_POSTHOG_HOST` | Optional PostHog instance host (defaults to PostHog US cloud) |

These identifiers are compiled into the application. Do not place private
signing keys or unrelated service credentials in Dart defines.

For tagged GitHub builds, configure the PostHog values as repository Actions
variables with the same names. The PostHog project API key is a public project
token, not a personal API key.

### Common commands

Run `make help` for the full list of targets and options.

```sh
# Run the desktop app
make flutter-run

# Build the Rust library explicitly
make flutter-build-native
make flutter-build-native PROFILE=release

# Build packages for the current platform
make flutter-package

# Regenerate platform icons after editing the canonical sources
make icons-generate
make icons-verify
```

The [Nauterm RS client](nauterm-rs/README.md) shares the Rust Cargo workspace and
core with Flutter. Run `make rs-run`, `make rs-build`, or `make rs-check` from this
repository root. Its README covers development, packaging and data directories.
The clients keep their local databases, configuration, OS credentials and
workspace state independent. They use the same sync format and default remote
filename, allowing resources to synchronize through a shared remote target.

Native compilation is integrated into the macOS Xcode, Linux CMake, and Windows
packaging pipelines. The explicit native targets are mainly useful while
working directly on the Rust layer. To build Mosh from source with
`make flutter-build-native`, place the `nauterm-mosh` workspace next to this
repository or point `NAUTERM_MOSH_REPO_DIR` at it.

## Tests and quality checks

Run the checks relevant to a change before opening a pull request:

```sh
dart format --output=none --set-exit-if-changed lib test test_integration
flutter analyze
flutter test

cargo fmt --all -- --check
cargo clippy \
  -p nauterm_core -p nauterm-rs --all-targets --locked -- -D warnings
cargo test \
  --manifest-path native/nauterm_core/Cargo.toml \
  --locked --features test-credential-store
```

**Quality Gates** runs for pull requests targeting `main` and pushes to `main`.
It checks Flutter, Rust, release metadata, generated assets, licenses, and the
Mosh ABI on Linux. The GPUI jobs compile and test the Rust client on Linux, macOS,
and Windows, and assemble the macOS app bundle. You can also run the workflow
manually to choose a client and enable desktop integration tests. UI verification
is manual.

Tag a commit after Quality Gates passes. **Release Packages** validates the tag,
runs integration tests in its packaging matrix, and builds and publishes packages
with checksums for the selected client. Each client, operating system, and
architecture combination has its own build job.

- `v0.4.2` publishes both clients as **Nauterm 0.4.2**. Their versions must match.
- `flutter-v0.4.2` publishes only Flutter as **Nauterm 0.4.2 (Flutter)**, using `pubspec.yaml`.
- `rs-v0.4.2` publishes only Rust as **Nauterm RS 0.4.2**, using the Cargo workspace version.

Stable releases advance the selected clients' update feeds on the
`nauterm-update-feeds` branch after all packages are uploaded. A combined
release advances both feeds if its version is newer for each client. The
workflow publishes feeds to the same repository as the release assets.

Builds that still use GitHub's repository-wide Latest release need a one-time
manual upgrade to join these channels. New releases leave that legacy Latest
entry in place so existing clients keep seeing the release they expect.

## Project structure

| Path | Responsibility |
| --- | --- |
| `lib/` | Flutter application, settings, workspace, terminal UI, and FFI bindings |
| `nauterm-rs/` | GPUI desktop client, sharing the native core through its Rust API |
| `Cargo.toml`, `Cargo.lock` | Shared Rust workspace, release version and dependency lockfile |
| `native/nauterm_core/` | Rust database, cryptography, terminal, SSH, serial, sync, and transport implementation |
| `assets/` | Localization, themes, icons, presets, and third-party notices |
| `macos/`, `linux/`, `windows/` | Desktop runners and platform build integration |
| `scripts/` | Local development, asset generation, packaging, and CI utilities |
| `third_party/` | Vendored source and verified native artifacts |
| `test/` | Flutter unit and widget tests |
| `test_integration/` | Cross-platform terminal and native integration tests |

The native terminal layer supports both `alacritty_terminal` and the pinned
`libghostty-vt` submodule. Every session owns its selected emulator inside a
dedicated single-thread actor; Dart communicates with it through a small FFI
boundary. Ghostty sessions additionally render Kitty Graphics Protocol images.
The Mosh implementation is maintained in the separately versioned
`nauterm-mosh` repository; this repository pins its source revision and
verifies the bundled library checksums and ABI.

## Acknowledgements

Nauterm would not be possible without these excellent open-source projects:

- [NativeAPI](https://github.com/libnativeapi/nativeapi-flutter) — native
  desktop integration for Flutter
- [alacritty_terminal](https://github.com/alacritty/alacritty) — terminal
  emulation
- [libghostty-vt](https://github.com/ghostty-org/ghostty) — optional terminal
  emulation with Kitty graphics support
- [lucide_icons_flutter](https://github.com/vqh2602/lucide-flutter-main) —
  Lucide icons for Flutter
- [flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus)
  — Markdown rendering for Flutter
- [Russh](https://github.com/warp-tech/russh) — SSH protocol implementation
  in Rust
- [russh-sftp](https://github.com/AspectUnk/russh-sftp) — SFTP protocol support
  for Russh
- [rusqlite](https://github.com/rusqlite/rusqlite) — SQLite bindings and
  SQLCipher integration
- [keyring-rs](https://github.com/hwchen/keyring-rs) — native operating-system
  credential storage
- [Apache OpenDAL](https://github.com/apache/opendal) — unified access to cloud
  storage services

Our sincere thanks to their maintainers and contributors.

## Contributing

Bug reports, focused pull requests, and suggestions that improve existing
functionality are welcome. Useful contributions include correctness,
usability, accessibility, performance, reliability, security, platform
compatibility, localization, tests, and documentation.

Nauterm prioritizes refining its existing capabilities. New features are
considered cautiously and should provide clear user value without introducing
disproportionate complexity or maintenance cost. Larger proposals may be
deferred while the existing experience is stabilized.

1. Search existing issues before opening a new one.
2. Prefer improvements to existing Nauterm capabilities; explain the value and
   long-term cost of any new feature proposal.
3. Keep changes scoped and add regression coverage for behavioral fixes.
4. Run formatting, analysis, and the relevant Flutter and Rust tests.
5. Explain user-visible changes, compatibility impact, and platform-specific
   behavior in the pull request.

Use the repository's
[issue tracker](https://github.com/korvect/nauterm/issues) for reproducible bug
reports, improvement proposals, and carefully scoped feature discussions.

## License

Nauterm is distributed under the
[MIT License with Commons Clause License Condition v1.0](LICENSE).

You may use, inspect, modify, and redistribute the source under those terms,
but the Commons Clause restricts selling a product or service whose value
derives substantially from Nauterm. This is a **source-available license, not
an OSI-approved open-source license**. Review the complete license before
redistributing Nauterm or using it commercially.
