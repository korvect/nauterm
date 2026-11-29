#!/usr/bin/env python3
"""Publish client update pointers and signed appcasts to their stable Git URLs."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


FEEDS_REF = "refs/heads/nauterm-update-feeds"
CLIENTS = {"all": ("flutter", "rs"), "flutter": ("flutter",), "rust": ("rs",)}
TAG_PREFIX = {"all": "v", "flutter": "flutter-v", "rust": "rs-v"}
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


def current_order(repository, parent, path):
    if parent is None or not git(repository, "ls-tree", parent, "--", path).stdout:
        return None
    previous = json.loads(git(repository, "show", f"{parent}:{path}").stdout)
    if not isinstance(previous, dict):
        raise ValueError(f"Invalid feed pointer: {path}")
    build = previous.get("build", 0)
    if type(build) is not int or not 0 <= build <= 65535:
        raise ValueError(f"Invalid build number in {path}")
    return version_key(previous.get("version")), build


def publish(repository, client, version, tag, build, artifacts):
    order = version_key(version), build
    if tag != f"{TAG_PREFIX[client]}{version}":
        raise ValueError(f"Tag {tag!r} does not match client={client} version={version}")
    if not 1 <= build <= 65535:
        raise ValueError("Build number must be from 1 through 65535")
    pointer = (json.dumps({"version": version, "tag": tag, "build": build}) + "\n").encode()
    feeds = {}
    for channel in CLIENTS[client]:
        files = {f"{channel}/latest.json": pointer}
        prefix = "appcast-rs" if channel == "rs" else "appcast"
        for arch in ("x86_64", "arm64"):
            name = f"{prefix}-{arch}.xml"
            payload = (artifacts / name).read_bytes()
            if not payload.strip():
                raise ValueError(f"Empty appcast: {name}")
            files[f"{channel}/{name}"] = payload
        feeds[channel] = files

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
            for channel, files in feeds.items():
                previous = current_order(repository, parent, f"{channel}/latest.json")
                if previous is not None and previous >= order:
                    continue
                changed.append(channel)
                for path, payload in files.items():
                    blob = git(repository, "hash-object", "-w", "--stdin", data=payload).stdout.decode().strip()
                    git(repository, "update-index", "--add", "--cacheinfo", f"100644,{blob},{path}", env=env)
            if not changed:
                print(f"Selected update channels already have {version} build {build} or newer.")
                return

            tree = git(repository, "write-tree", env=env).stdout.decode().strip()
            parents = ("-p", parent) if parent else ()
            commit = git(
                repository, "-c", "user.name=github-actions[bot]", "-c",
                "user.email=41898282+github-actions[bot]@users.noreply.github.com",
                "commit-tree", tree, *parents, "-m", f"Publish {tag} update feeds",
            ).stdout.decode().strip()
            result = git(repository, "push", "--no-follow-tags", "origin", f"{commit}:{FEEDS_REF}", check=False)
            if not result.returncode:
                print(f"Published {tag} update feeds for {', '.join(changed)}.")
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
    args = parser.parse_args()
    try:
        publish(Path.cwd(), args.client, args.version, args.tag, args.build, args.artifacts)
    except (OSError, RuntimeError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
