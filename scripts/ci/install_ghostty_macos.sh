#!/usr/bin/env bash
set -euo pipefail

# Keep the release version in sync with GHOSTTY_LIB_VERSION in build.rs.
version=1.0.2
archive="ghostty-vt-$version.xcframework.zip"
url="https://release.files.ghostty.org/libghostty-vt/$version/$archive"
work_dir="$(mktemp -d "${RUNNER_TEMP:?}/nauterm-ghostty-vt.XXXXXX")"
cache_dir="$RUNNER_TEMP/nauterm-ghostty-vt-archives"
cached_archive="$cache_dir/$archive"
cd "$work_dir"

# From the signed SHA256SUMS published with this release.
expected_sha256=15477209ce86ad1c944f217e925c84acf796ecc51aba7a935aaa1a7769890bd6
verify_archive() {
  printf '%s  %s\n' "$expected_sha256" "$1" | shasum -a 256 --check --status
}

if [[ -f "$cached_archive" ]] && verify_archive "$cached_archive"; then
  echo "Using verified libghostty-vt $version macOS archive from cache."
else
  echo "Downloading $url"
  curl --fail --silent --show-error --location --retry 3 --max-time 120 \
    --output "$archive" "$url"
  if ! verify_archive "$archive"; then
    echo "libghostty-vt archive checksum mismatch for $archive" >&2
    exit 1
  fi
  mkdir -p "$cache_dir"
  mv -f "$archive" "$cached_archive"
fi

lib_dir=ghostty-vt.xcframework/macos-arm64_x86_64
unzip -q "$cached_archive" "$lib_dir/*"
archs="$(lipo -archs "$lib_dir/libghostty-vt.a")"
for arch in arm64 x86_64; do
  if [[ " $archs " != *" $arch "* ]]; then
    echo "libghostty-vt archive missing the $arch slice: $archs" >&2
    exit 1
  fi
done

printf 'NAUTERM_GHOSTTY_VT_LIB_DIR=%s\n' "$work_dir/$lib_dir" >> "${GITHUB_ENV:?}"
