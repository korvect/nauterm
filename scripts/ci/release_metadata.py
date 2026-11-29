#!/usr/bin/env python3
"""Resolve client versions, tag scope, and titles for Nauterm releases."""

import argparse
import os
from pathlib import Path
import re
import sys


NUMBER = r"(?:0|[1-9][0-9]*)"
VERSION = re.compile(rf"{NUMBER}\.{NUMBER}\.{NUMBER}(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?")
CLIENTS = ("all", "flutter", "rust")
RUST_PACKAGES = {
    "nauterm_core": "native/nauterm_core",
    "nauterm_cmd_integration": "native/nauterm_cmd_integration",
    "nauterm-rs": "nauterm-rs",
}


def read_versions(project):
    pubspec = (project / "pubspec.yaml").read_text(encoding="utf-8")
    cargo = (project / "Cargo.toml").read_text(encoding="utf-8")
    flutter = re.search(r"^version:[ \t]+(\S+)", pubspec, re.MULTILINE)
    workspace = re.search(r"^\[workspace\.package\]\s*([^\[]+)", cargo, re.MULTILINE)
    rust = workspace and re.search(r'^version\s*=\s*"([^"\n]+)"', workspace[1], re.MULTILINE)
    versions = {
        "flutter": flutter[1].split("+", 1)[0] if flutter else "",
        "rust": rust[1] if rust else "",
    }
    for client, version in versions.items():
        if not VERSION.fullmatch(version):
            raise ValueError(f"Invalid {client} version: {version!r}")
    return versions


def check_rust_lock(project, version):
    lock = (project / "Cargo.lock").read_text(encoding="utf-8")
    packages = re.findall(r'^name = "([^"\n]+)"\nversion = "([^"\n]+)"', lock, re.MULTILINE)
    for package, directory in RUST_PACKAGES.items():
        manifest = project / directory / "Cargo.toml"
        if "version.workspace = true" not in manifest.read_text(encoding="utf-8").splitlines():
            raise ValueError(f"{directory}/Cargo.toml must inherit the Rust workspace version")
        if (package, version) not in packages:
            raise ValueError(f"Cargo.lock must contain {package} {version}")


def release_plan(versions, requested_client, tag=None):
    plan = {
        "client": requested_client,
        "flutter_version": versions["flutter"],
        "rust_version": versions["rust"],
        "publish": "false",
        "prerelease": "false",
        "version": "",
        "title": "",
    }
    if tag is None:
        return plan

    for prefix, release_client in (("rs-v", "rust"), ("flutter-v", "flutter"), ("v", "all")):
        if tag.startswith(prefix):
            version = tag[len(prefix):]
            break
    else:
        raise ValueError(f"Invalid release tag {tag!r}; expected v, flutter-v, or rs-v")
    if not VERSION.fullmatch(version):
        raise ValueError(f"Invalid version in release tag {tag!r}")

    clients = ("flutter", "rust") if release_client == "all" else (release_client,)
    for client in clients:
        if version != versions[client]:
            raise ValueError(f"Tag {tag} expects {client} {version}, found {versions[client]}")
    if requested_client != "all" and requested_client not in clients:
        raise ValueError(f"Client {requested_client} is outside the scope of tag {tag}")

    client = release_client if requested_client == "all" else requested_client
    title = {
        "all": f"Nauterm {version}",
        "flutter": f"Nauterm {version} (Flutter)",
        "rust": f"Nauterm RS {version}",
    }[release_client]
    plan.update(
        client=client,
        publish="true" if client == release_client else "false",
        prerelease="true" if "-" in version else "false",
        version=version,
        title=title,
    )
    return plan


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--client", choices=CLIENTS, default="all")
    output = parser.add_mutually_exclusive_group()
    output.add_argument("--plan", action="store_true", help="write the build plan to GITHUB_OUTPUT")
    output.add_argument("--version-only", action="store_true", help="print one client version")
    args = parser.parse_args()
    if args.version_only and args.client == "all":
        parser.error("--version-only requires --client flutter or --client rust")

    project = Path(__file__).resolve().parents[2]
    try:
        versions = read_versions(project)
        check_rust_lock(project, versions["rust"])
        tag = os.environ.get("GITHUB_REF_NAME", "") if os.environ.get("GITHUB_REF_TYPE") == "tag" else None
        plan = release_plan(versions, args.client, tag)
        if args.plan:
            with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as stream:
                for key, value in plan.items():
                    stream.write(f"{key}={value}\n")
        elif args.version_only:
            print(versions[args.client])
        else:
            print(f"Release versions verified: Flutter {versions['flutter']}, RS {versions['rust']}")
    except (OSError, ValueError, KeyError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
