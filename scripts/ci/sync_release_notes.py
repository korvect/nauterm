"""Refresh the notes of an existing stable release without republishing packages."""

import json
from pathlib import Path
import sys

from .publish_update_feeds import (
    CLIENTS, TAG_PREFIX, VERSION, current_manifest, encode_manifest, release_notes, write_feeds,
)


def sync_notes(repository, release):
    if release["isDraft"] or release["isPrerelease"]:
        return
    tag = release["tagName"]
    for client, prefix in TAG_PREFIX.items():
        if tag.startswith(prefix) and VERSION.fullmatch(tag[len(prefix):]):
            break
    else:
        return

    notes = release_notes(release["body"])

    def changes(parent):
        # Recheck each pointer on every push retry. One client may already
        # have moved to a newer release while the other still uses this tag.
        for channel in CLIENTS[client]:
            path = f"{channel}/latest.json"
            manifest = current_manifest(repository, parent, path)
            if not manifest or manifest.get("tag") != tag or "packages" not in manifest:
                continue
            if release_notes(manifest.get("release_notes")) == notes:
                continue
            manifest["release_notes"] = notes
            yield channel, {path: encode_manifest(manifest)}

    write_feeds(repository, f"Sync {tag} release notes", changes)


if __name__ == "__main__":
    sync_notes(Path.cwd(), json.load(sys.stdin))
