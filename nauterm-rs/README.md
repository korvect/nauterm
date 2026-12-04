# Nauterm RS

Nauterm RS is the native Rust desktop client of Nauterm, built with
[GPUI](https://www.gpui.rs). It offers the same features as the Flutter client
at the repository root and shares its Rust core, but keeps its own data and
release channel.

For features, installation, and the security model, see the
[main README](../README.md). This document covers what is specific to
Nauterm RS: building it, where it stores data, how it is structured, and how it
is packaged.

## Quick start

From the repository root:

```sh
make rs-run
```

To try it without touching your real profile:

```sh
NAUTERM_RS_DATA_DIR=/tmp/nauterm-rs-test make rs-run
```

## Development

### Prerequisites

Use the Rust toolchain pinned in `../rust-toolchain.toml` and the native build
prerequisites listed in the [main README](../README.md#building-from-source).

On Linux, GPUI always builds both X11 and Wayland support, so the X11
development libraries are required even in a Wayland session. On Ubuntu,
install the same packages as `.github/workflows/quality-gates.yml`:

```sh
sudo apt-get install -y clang cmake libasound2-dev libclang-dev \
  libdbus-1-dev libdecor-0-0 libdecor-0-plugin-1-gtk \
  libfontconfig1-dev libfreetype6-dev libgtk-3-dev \
  libpipewire-0.3-dev libssl-dev libudev-dev libvulkan-dev \
  libwayland-dev libxcb1-dev libxcb-shape0-dev libxcb-xfixes0-dev \
  libxkbcommon-dev libxkbcommon-x11-dev pkg-config
```

> [!TIP]
> `unable to find library -lxkbcommon-x11` means `libxkbcommon-x11-dev` is
> missing. The `libxkbcommon-x11.so.0` runtime alone does not provide the
> linker name.

On GNOME Wayland, standard window titlebars are drawn by libdecor's GTK plugin;
the main window keeps its own controls.

### Build, run, and check

Run these from the repository root:

| Command | What it does |
| --- | --- |
| `make rs-run` | Builds and launches the app |
| `make rs-build` | Builds the debug executable without launching it |
| `make rs-check` | Runs `cargo check` on all Nauterm RS targets |
| `cargo fmt --all --check` | Verifies formatting |
| `cargo clippy -p nauterm_core -p nauterm-rs --all-targets --locked -- -D warnings` | Lints the client and the core |
| `cargo test -p nauterm-rs --locked` | Runs the unit tests |

### How `make rs-run` launches the app

- **macOS:** builds an application bundle so AppKit can resolve the app
  identity, compiled icon, and bundled frameworks. The build scripts stage the
  Mosh libraries.
- **Linux:** builds a local AppDir under Cargo's target directory and runs its
  `AppRun`. It also refreshes a hidden, user-local desktop entry and icon from
  the same metadata used for the Linux packages, so Wayland shells can match the
  development app ID to the Nauterm RS name and icon. `NoDisplay` keeps this
  entry out of the app menu, and the executable is never installed. To remove
  the entry, delete
  `$XDG_DATA_HOME/applications/com.korvect.nauterm.rs.dev.desktop` (by default
  `~/.local/share/applications/com.korvect.nauterm.rs.dev.desktop`).

### Testing rules

Automated tests use pure models, mocks, in-memory databases, or isolated
temporary files. They must never open a persistent application database,
access real credentials, connect to live services, or enumerate hardware. UI
and interaction behavior is verified manually.

## Application data

Nauterm RS keeps all local data separate from the Flutter client: database,
configuration, known hosts, themes, history, recordings, backups, and
workspace recovery state.

| Platform | Location |
| --- | --- |
| macOS | `~/Library/Application Support/Nauterm RS` |
| Windows | `%APPDATA%/Nauterm RS` |
| Linux | `$XDG_CONFIG_HOME/nauterm-rs` and `$XDG_DATA_HOME/nauterm-rs` (default: under your home directory) |

- `NAUTERM_RS_DATA_DIR` overrides these locations for development.
- Nauterm RS never copies or falls back to the Flutter client's data.
- Each client has a single `nauterm.sqlite`, which also holds its credential
  records.
- The OS keyring service is `com.korvect.nauterm.rs` (the Flutter client uses
  `com.korvect.nauterm`).

### Syncing with the Flutter client

Both clients use the same encrypted sync format and the same default remote
file name, `nauterm-sync.enc`. Point them at the same sync target with the same
Master Key to share resources between their separate databases. Provider
credentials, local key caches, preferences, and workspace state are never
synced.

The current reader (schema 5) also accepts schema 4 snapshots; new snapshots
are always written with the current schema.

## Architecture

- **Shared core.** `native/nauterm_core/` provides terminal emulation,
  transports, encrypted storage, sync, and recordings. Nauterm RS uses its Rust
  API directly with the `terminal-ghostty` feature; it does not load the core's
  dynamic library or call its C ABI, which only the Flutter client uses.
- **One Cargo workspace.** Both clients share a lockfile, release version, and
  `target/` directory. Dependency versions used by several crates are declared
  in the root `Cargo.toml`; each member crate enables the features it needs.
- **Forked UI stack.** `nauterm-rs/Cargo.toml` pins GPUI Kit to the
  `v0.11.0-nauterm` branch of
  [korvect/gpui-kit](https://github.com/korvect/gpui-kit/tree/v0.11.0-nauterm),
  which carries the shared interaction extensions. The workspace `Cargo.toml`
  pins the GPUI backend forks for
  [Linux](https://github.com/korvect/gpui-pre-linux),
  [macOS](https://github.com/korvect/gpui-pre-macos), and
  [Windows](https://github.com/korvect/gpui-pre-windows).
- **Product components.** [Shared components](src/components/README.md) provide
  common behavior with separate skins for the workspace, settings, and terminal.
  Settings pages, including AI and Sync & Backup, keep their own Nauterm RS
  layouts.
- **Fast startup.** Configuration and workspace metadata render first, while
  encrypted resources open on the database worker. Only the regions that need
  those resources wait for them; navigation and toolbars stay usable.

## Packaging and releases

Run these from the repository root:

```sh
# Regenerate third-party license notices
make licenses-generate CLIENT=rs

# Release packages for the current platform
make rs-package

# macOS: local debug bundle and signed Sparkle feed
make rs-bundle-macos
make rs-appcast
```

| Platform | Packages |
| --- | --- |
| macOS | DMG, app ZIP |
| Linux | AppImage archive, DEB, RPM |
| Windows | Setup executable, ZIP |

| Variable | Default | Purpose |
| --- | --- | --- |
| `ARCH` | Host architecture | Target architecture: `arm64` or `x86_64` |
| `DIST_DIR` | `dist` | Output directory for release packages |
| `CLEAN_DIST` | `1` | Set to `0` to keep existing packages when building on Linux or Windows |

The release profile enables ThinLTO, a single codegen unit, and stripped
symbols. Signing and publishing are configured in the
[release workflow](../.github/workflows/release-packages.yml).

### Tags and update channel

- `rs-v<version>` releases only Nauterm RS; the version comes from the Cargo
  workspace.
- `v<version>` releases both clients when they share that version.
- The updater reads the `rs/` channel on the `nauterm-update-feeds` branch.

### macOS specifics

- Bundles compile the shared `assets/icons/Nauterm.icon` source with `actool`.
- Sparkle reads the channel's `appcast-rs-arm64.xml` and
  `appcast-rs-x86_64.xml` feeds.
- `NAUTERM_UPDATE_REPOSITORY` and `SPARKLE_PUBLIC_ED_KEY` configure the client.
  `SPARKLE_PRIVATE_KEY` and `GITHUB_REF_NAME` are required to generate a signed
  release feed.
- `NAUTERM_SPARKLE_FRAMEWORK_DIR` lets you reuse an existing Sparkle framework.
