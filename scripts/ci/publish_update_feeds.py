#!/usr/bin/env python3
"""Publish client update manifests and signed appcasts to their stable Git URLs."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from .verify_release_packages import ARCHITECTURES, PLATFORMS, package_specs


FEEDS_REF = "refs/heads/nauterm-update-feeds"
CLIENTS = {"all": ("flutter", "rs"), "flutter": ("flutter",), "rust": ("rs",)}
TAG_PREFIX = {"all": "v", "flutter": "flutter-v", "rust": "rs-v"}
SHA256_LINE = re.compile(r"([0-9a-fA-F]{64}) [ *](.+)")
MAX_PACKAGE_BYTES = 4 * 1024 * 1024 * 1024
MAX_NOTES_LENGTH = 65536
VERSION = re.compile(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)")


def git(repository, *args, data=None, env=None, check=True):
    result = subprocess.run(
        ["git", *args], cwd=repository, input=data, env=env,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    if check and result.returncode:
        fail_git(args[0], result)
    return result


def fail_git(action, result):
    detail = result.stderr.decode(errors="replace").strip()
    raise RuntimeError(f"git {action} failed: {detail or result.returncode}")


def remote_tip(repository):
    result = git(repository, "ls-remote", "--exit-code", "--refs", "origin", FEEDS_REF, check=False)
    if result.returncode == 2:
        return None
    if result.returncode:
        fail_git("ls-remote", result)
    return result.stdout.decode().split()[0]


def version_key(version):
    if not isinstance(version, str) or not VERSION.fullmatch(version):
        raise ValueError(f"Invalid stable version: {version!r}")
    return tuple(map(int, version.split(".")))


def current_manifest(repository, parent, path):
    if parent is None or not git(repository, "ls-tree", parent, "--", path).stdout:
        return None
    previous = json.loads(git(repository, "show", f"{parent}:{path}").stdout)
    if not isinstance(previous, dict):
        raise ValueError(f"Invalid feed pointer: {path}")
    return previous


def current_order(repository, parent, path):
    previous = current_manifest(repository, parent, path)
    if previous is None:
        return None
    build = previous.get("build", 0)
    if type(build) is not int or not 0 <= build <= 65535:
        raise ValueError(f"Invalid build number in {path}")
    return version_key(previous.get("version")), build


def read_checksums(artifacts):
    checksums = {}
    for line in (artifacts / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines():
        if not (match := SHA256_LINE.fullmatch(line)):
            raise ValueError("Invalid release checksum entry")
        digest, name = match.groups()
        if name in checksums:
            raise ValueError(f"Duplicate release checksum for {name}")
        checksums[name] = digest.lower()
    return checksums


def release_notes(body):
    # gh's text output may add a trailing newline; JSON preserves GitHub's CRLF.
    return (body or "").replace("\r\n", "\n").rstrip("\n")[:MAX_NOTES_LENGTH]


def update_manifest(channel, version, tag, build, artifacts, repository, notes, checksums):
    release_base = f"https://github.com/{repository}/releases"
    packages = []
    for platform in PLATFORMS:
        for arch in ARCHITECTURES:
            specs = package_specs(channel, platform, arch, version, build)
            for kind, name in specs.items():
                size = (artifacts / name).stat().st_size
                if not 0 < size <= MAX_PACKAGE_BYTES:
                    raise ValueError(f"Invalid release package size for {name}")
                if name not in checksums:
                    raise ValueError(f"Missing release checksum for {name}")
                packages.append({
                    "platform": platform,
                    "arch": arch,
                    "format": kind,
                    "name": name,
                    "url": f"{release_base}/download/{tag}/{name}",
                    "size": size,
                    "sha256": checksums[name],
                })
    payload = {
        "version": version,
        "tag": tag,
        "build": build,
        "release_url": f"{release_base}/tag/{tag}",
        "release_notes": release_notes(notes),
        "packages": packages,
    }
    return encode_manifest(payload)


def encode_manifest(payload):
    return (json.dumps(payload, ensure_ascii=False) + "\n").encode()


def publish(repository, client, version, tag, build, artifacts, *, update_repository, notes):
    order = version_key(version), build
    if tag != f"{TAG_PREFIX[client]}{version}":
        raise ValueError(f"Tag {tag!r} does not match client={client} version={version}")
    if not 1 <= build <= 65535:
        raise ValueError("Build number must be from 1 through 65535")
    parts = update_repository.split("/")
    if len(parts) != 2 or any(
        part in (".", "..") or not re.fullmatch(r"[A-Za-z0-9_.-]+", part)
        for part in parts
    ):
        raise ValueError("The update repository must be owner/repository")
    checksums = read_checksums(artifacts)
    feeds = {}
    for channel in CLIENTS[client]:
        manifest = update_manifest(
            channel, version, tag, build, artifacts, update_repository, notes, checksums
        )
        files = {f"{channel}/latest.json": manifest}
        prefix = "appcast-rs" if channel == "rs" else "appcast"
        for arch in ("x86_64", "arm64"):
            name = f"{prefix}-{arch}.xml"
            payload = (artifacts / name).read_bytes()
            if not payload.strip():
                raise ValueError(f"Empty appcast: {name}")
            files[f"{channel}/{name}"] = payload
        feeds[channel] = files

    def changes(parent):
        for channel, files in feeds.items():
            previous = current_order(repository, parent, f"{channel}/latest.json")
            if previous is None or previous < order:
                yield channel, files

    write_feeds(repository, f"Publish {tag} update feeds", changes)


def write_feeds(repository, message, changes):
    # Reuse checkout credentials and objects. A temporary index keeps the
    # checkout and its normal Git index out of the feed commit.
    with tempfile.TemporaryDirectory(prefix="nauterm-update-feeds-") as temporary:
        env = {**os.environ, "GIT_INDEX_FILE": str(Path(temporary) / "index")}
        parent = remote_tip(repository)
        for _ in range(5):
            if parent is not None:
                # Do not fetch tags or update the corresponding tracking ref.
                git(repository, "fetch", "--no-tags", "--no-write-fetch-head", "--refmap=", "origin", FEEDS_REF)
            git(repository, "read-tree", parent or "--empty", env=env)

            changed = []
            for channel, files in changes(parent):
                changed.append(channel)
                for path, payload in files.items():
                    blob = git(repository, "hash-object", "-w", "--stdin", data=payload).stdout.decode().strip()
                    git(repository, "update-index", "--add", "--cacheinfo", f"100644,{blob},{path}", env=env)
            if not changed:
                print(f"{message}: no changes needed.")
                return

            tree = git(repository, "write-tree", env=env).stdout.decode().strip()
            parents = ("-p", parent) if parent else ()
            commit = git(
                repository, "-c", "user.name=github-actions[bot]", "-c",
                "user.email=41898282+github-actions[bot]@users.noreply.github.com",
                "commit-tree", tree, *parents, "-m", message,
            ).stdout.decode().strip()
            result = git(repository, "push", "--no-follow-tags", "origin", f"{commit}:{FEEDS_REF}", check=False)
            if not result.returncode:
                print(f"{message}: {', '.join(changed)}.")
                return
            new_parent = remote_tip(repository)
            if new_parent == parent:
                fail_git("push", result)
            # A concurrent release advanced the branch. Rebuild our commit on
            # its new tip to merge the feeds without force-pushing.
            parent = new_parent
    raise RuntimeError("The update feeds branch changed repeatedly. Retry publication.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", choices=CLIENTS, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--build", type=int, required=True)
    parser.add_argument("--artifacts", type=Path, required=True)
    parser.add_argument("--repository", required=True)
    parser.add_argument("--release-notes", type=Path, required=True)
    args = parser.parse_args()
    try:
        publish(
            Path.cwd(), args.client, args.version, args.tag, args.build, args.artifacts,
            update_repository=args.repository,
            notes=args.release_notes.read_text(encoding="utf-8"),
        )
    except (OSError, RuntimeError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
