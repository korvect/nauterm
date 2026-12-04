# Contributing to Nauterm

Thanks for helping improve Nauterm. This guide covers how to propose changes,
local build configuration, the checks to run, and how releases are produced.
For prerequisites and how to run the clients, start with
[Building from source](README.md#building-from-source).

## Before you start

Nauterm prioritizes refining what already exists. Fixes and improvements to
correctness, usability, accessibility, performance, reliability, security,
platform support, translations, tests, and documentation are always welcome.
New features should bring clear value to users without disproportionate
complexity or maintenance cost; larger proposals may be deferred while the
current experience is stabilized.

1. Search the [issue tracker](https://github.com/korvect/nauterm/issues)
   before opening a new issue.
2. For a new feature, open an issue first and explain its value and long-term
   cost.
3. Keep pull requests focused, and add regression tests for behavior fixes.
4. Run the checks below that are relevant to your change.
5. In the pull request, describe user-visible changes, compatibility impact,
   and any platform-specific behavior.

Never include credentials, private keys, database files, or raw terminal
recordings in issues or pull requests.

## Local build configuration

Optional compile-time settings go in `.env.build.local` (ignored by Git), one
unquoted `NAME=value` per line:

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
| `NAUTERM_UPDATE_REPOSITORY` | GitHub repository checked for application updates |
| `NAUTERM_GITHUB_CLIENT_ID` | GitHub Device Flow client for Gist sync |
| `NAUTERM_GOOGLE_CLIENT_ID` | Desktop OAuth client shared by Google Drive and Google Cloud Storage |
| `NAUTERM_GOOGLE_CLIENT_SECRET` | Google OAuth secret, for clients that require one |
| `NAUTERM_ONEDRIVE_CLIENT_ID` | OneDrive OAuth client |
| `NAUTERM_DROPBOX_CLIENT_ID` | Dropbox OAuth client |
| `NAUTERM_POSTHOG_API_KEY` | PostHog project API key; analytics stay off when empty |
| `NAUTERM_POSTHOG_HOST` | PostHog host (defaults to PostHog US Cloud) |

These values are compiled into the application. Never put signing keys or
unrelated secrets here. For tagged GitHub builds, set the PostHog values as
repository Actions variables with the same names; the project API key is a
public token, not a personal API key.

### Native libraries

Native compilation is part of the macOS Xcode, Linux CMake, and Windows
packaging pipelines, so you rarely need to build it by hand. When working on
the Rust layer directly:

```sh
make flutter-build-native
make flutter-build-native PROFILE=release
```

`make flutter-run` uses the bundled Mosh library for the current platform. Set
`NAUTERM_MOSH_LIB_DIR` to use another prebuilt library. To build Mosh from
source, place the `nauterm-mosh` repository next to this one or set
`NAUTERM_MOSH_REPO_DIR`.

### Architecture notes

- The terminal layer supports both `alacritty_terminal` and the pinned
  `libghostty-vt` release. Each session owns its emulator inside a dedicated
  single-thread actor. Ghostty sessions can also render Kitty graphics.
- The Flutter client talks to `native/nauterm_core` through a small FFI
  boundary; Nauterm RS calls its Rust API directly. See the
  [Nauterm RS README](nauterm-rs/README.md) for client-specific details.
- Mosh is maintained in the separately versioned `nauterm-mosh` repository.
  This repository pins its source revision and verifies the bundled library
  checksums and ABI.

## Checks

```sh
# Flutter
dart format --output=none --set-exit-if-changed lib test test_integration
flutter analyze
cargo build -p nauterm_core --locked --features test-credential-store
test_data_dir=$(mktemp -d) &&
  NAUTERM_DATA_DIR="$test_data_dir" flutter test --no-pub

# Rust
cargo fmt --all -- --check
cargo clippy -p nauterm_core -p nauterm-rs --all-targets --locked -- -D warnings
cargo test --manifest-path native/nauterm_core/Cargo.toml --locked --features test-credential-store
cargo test -p nauterm-rs --locked
```

After editing the canonical icon sources, run `make icons-generate` and
`make icons-verify`.

Automated tests must not open real application databases, use real
credentials, contact live services, or enumerate hardware. UI behavior is
verified manually.

## Continuous integration

**Quality Gates** runs on pull requests to `main` and on pushes to `main`. It
checks Flutter, Rust, release metadata, generated assets, licenses, and the
Mosh ABI on Linux, and compiles and tests Nauterm RS on Linux, macOS, and
Windows. It can also be started manually to pick a client and enable desktop
integration tests.

## Releases

Tag a commit once Quality Gates has passed. **Release Packages** validates the
tag, runs integration tests, and builds and publishes packages with checksums,
with one job per client, OS, and architecture.

| Tag | Publishes | Version source |
| --- | --- | --- |
| `vX.Y.Z` | Both clients as **Nauterm X.Y.Z** | Must match in `pubspec.yaml` and `Cargo.toml` |
| `flutter-vX.Y.Z` | Flutter only, as **Nauterm X.Y.Z (Flutter)** | `pubspec.yaml` |
| `rs-vX.Y.Z` | Nauterm RS only, as **Nauterm RS X.Y.Z** | Cargo workspace |

After all packages are uploaded, stable releases advance the update feeds on
the `nauterm-update-feeds` branch for each client whose version is newer.
Feeds are published to the same repository as the release assets.

Older builds that still follow GitHub's repository-wide Latest release need a
one-time manual upgrade to move onto these feeds. New releases leave that
legacy Latest entry untouched so existing installations keep receiving the
package they expect.
