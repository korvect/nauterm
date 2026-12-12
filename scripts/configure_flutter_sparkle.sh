#!/usr/bin/env bash
set -euo pipefail

arch="${1:?macOS architecture is required}"
case "$arch" in
  arm64|x86_64) ;;
  *)
    echo "Unsupported Flutter Sparkle architecture: $arch" >&2
    exit 1
    ;;
esac

project_root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
config="$project_root/macos/Flutter/ephemeral/Sparkle.xcconfig"
public_key="${SPARKLE_PUBLIC_ED_KEY:-}"
if [[ -z "$public_key" ]]; then
  rm -f "$config"
  exit 0
fi

repository="${NAUTERM_UPDATE_REPOSITORY:-}"
if [[ ! "$repository" =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]]; then
  echo 'NAUTERM_UPDATE_REPOSITORY must be owner/repository when Sparkle is enabled.' >&2
  exit 1
fi

mkdir -p "$(dirname -- "$config")"
escaped_public_key="${public_key//\//\$(SLASH)}"
{
  printf '%s\n' 'SLASH = /'
  printf 'SPARKLE_PUBLIC_ED_KEY = %s\n' "$escaped_public_key"
  printf 'SPARKLE_FEED_URL = https:/$()/raw.githubusercontent.com/%s/nauterm-update-feeds/flutter/appcast-%s.xml\n' \
    "$repository" "$arch"
} > "$config"
