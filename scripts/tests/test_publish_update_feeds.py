import concurrent.futures
import hashlib
import json
from pathlib import Path
import subprocess
import shutil
import tempfile
import threading
import unittest
from unittest.mock import patch

from scripts.ci import publish_update_feeds as feeds
from scripts.ci.sync_release_notes import sync_notes


class PublishUpdateFeedsTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repository = self.root / "checkout"
        self.remote = self.root / "origin.git"
        self.artifacts = self.root / "artifacts"
        self.artifacts.mkdir()
        self.git(self.root, "init", "--quiet", "--bare", str(self.remote))
        self.git(self.root, "init", "--quiet", str(self.repository))
        self.git(self.repository, "remote", "add", "origin", str(self.remote))
        (self.repository / "keep").write_text("untouched\n")
        self.git(self.repository, "add", "keep")
        self.initial_status = self.git(self.repository, "status", "--porcelain")

    def git(self, cwd, *args):
        return subprocess.check_output(["git", *args], cwd=cwd, text=True)

    def make_appcasts(self, build, directory=None):
        directory = directory or self.artifacts
        for prefix in ("appcast", "appcast-rs"):
            for arch in ("x86_64", "arm64"):
                name = f"{prefix}-{arch}.xml"
                (directory / name).write_text(f"<rss>{name} build {build}</rss>\n")

    def make_packages(self, client, version, build, directory):
        checksums = []
        for channel in feeds.CLIENTS[client]:
            for platform in feeds.PLATFORMS:
                for arch in feeds.ARCHITECTURES:
                    for name in feeds.package_specs(channel, platform, arch, version, build).values():
                        blob = name.encode()
                        (directory / name).write_bytes(blob)
                        checksums.append(f"{hashlib.sha256(blob).hexdigest()}  {name}")
        (directory / "SHA256SUMS.txt").write_text("\n".join(checksums) + "\n")

    def publish(self, client, version, build, artifacts=None):
        tag = f"{feeds.TAG_PREFIX[client]}{version}"
        with tempfile.TemporaryDirectory(dir=self.root) as temporary:
            release = Path(temporary)
            for path in (artifacts or self.artifacts).glob("appcast*.xml"):
                shutil.copyfile(path, release / path.name)
            self.make_packages(client, version, build, release)
            feeds.publish(
                self.repository, client, version, tag, build, release,
                update_repository="example/nauterm", notes="Example release notes.",
            )

    def snapshot(self, path):
        return self.git(self.remote, "show", f"{feeds.FEEDS_REF}:{path}")

    def edit_notes(self, tag, body, **flags):
        sync_notes(self.repository, {
            "tagName": tag, "body": body, "isDraft": False, "isPrerelease": False, **flags,
        })

    def test_edited_notes_only_change_matching_manifests(self):
        self.make_appcasts(100)
        self.publish("all", "0.4.7", 100)
        before = feeds.remote_tip(self.repository)
        paths = ["flutter/latest.json", "rs/latest.json"]
        manifests = {path: json.loads(self.snapshot(path)) for path in paths}
        notes = '## 更新\n\n| Client | Download |\n|---|---|\n| RS | [ZIP](https://example.com) |'
        self.edit_notes("v0.4.7", notes.replace("\n", "\r\n") + "\r\n")
        after = feeds.remote_tip(self.repository)
        self.assertEqual(self.git(self.remote, "diff", "--name-only", before, after).splitlines(), paths)
        for path, previous in manifests.items():
            self.assertEqual(json.loads(self.snapshot(path)), {**previous, "release_notes": notes})
        self.edit_notes("v0.4.7", notes)
        self.assertEqual(feeds.remote_tip(self.repository), after)
        self.assertEqual(self.git(self.repository, "status", "--porcelain"), self.initial_status)

    def test_notes_skip_drafts_prereleases_and_superseded_channels(self):
        self.edit_notes("v0.4.7", "Not published yet")
        self.assertIsNone(feeds.remote_tip(self.repository))
        self.make_appcasts(100)
        self.publish("all", "0.4.7", 100)
        self.publish("rust", "0.4.8", 101)
        before = feeds.remote_tip(self.repository)
        self.edit_notes("v0.4.7", "Draft", isDraft=True)
        self.edit_notes("v0.4.7", "Preview", isPrerelease=True)
        self.edit_notes("v0.4.6", "Older release")
        self.edit_notes("flutter-v0.4.7", "Same version, different tag")
        self.assertEqual(feeds.remote_tip(self.repository), before)
        self.edit_notes("v0.4.7", "Flutter only")
        self.assert_manifest("rs", "0.4.8", "rs-v0.4.8", 101)
        self.edit_notes("rs-v0.4.8", "")
        self.assertEqual(json.loads(self.snapshot("rs/latest.json"))["release_notes"], "")
        self.assertEqual(json.loads(self.snapshot("flutter/latest.json"))["release_notes"], "Flutter only")

    def test_edit_retry_rechecks_tag_after_a_concurrent_release(self):
        self.make_appcasts(100)
        self.publish("all", "0.4.7", 100)
        original_git = feeds.git
        publish_first = True

        def git_with_new_release(repository, *args, **kwargs):
            nonlocal publish_first
            if args[0] == "push" and publish_first:
                publish_first = False
                self.make_appcasts(101)
                self.publish("flutter", "0.4.8", 101)
            return original_git(repository, *args, **kwargs)

        with patch.object(feeds, "git", git_with_new_release):
            self.edit_notes("v0.4.7", "Revised notes")

        self.assert_manifest("flutter", "0.4.8", "flutter-v0.4.8", 101)
        self.assertEqual(json.loads(self.snapshot("rs/latest.json"))["release_notes"], "Revised notes")

    def assert_manifest(self, channel, version, tag, build):
        payload = json.loads(self.snapshot(f"{channel}/latest.json"))
        self.assertEqual((payload["version"], payload["tag"], payload["build"]), (version, tag, build))
        self.assertEqual(payload["release_url"], f"https://github.com/example/nauterm/releases/tag/{tag}")
        self.assertEqual(payload["release_notes"], "Example release notes.")
        expected = [
            {
                "platform": platform,
                "arch": arch,
                "format": kind,
                "name": name,
                "url": f"https://github.com/example/nauterm/releases/download/{tag}/{name}",
                "size": len(name.encode()),
                "sha256": hashlib.sha256(name.encode()).hexdigest(),
            }
            for platform in feeds.PLATFORMS
            for arch in feeds.ARCHITECTURES
            for kind, name in feeds.package_specs(channel, platform, arch, version, build).items()
        ]
        self.assertEqual(payload["packages"], expected)

    def test_combined_and_single_publish_preserve_other_channel(self):
        self.make_appcasts(100)
        self.publish("all", "0.4.1", 100)
        self.assert_manifest("flutter", "0.4.1", "v0.4.1", 100)
        self.assert_manifest("rs", "0.4.1", "v0.4.1", 100)

        self.make_appcasts(101)
        self.publish("rust", "0.4.2", 101)
        self.assert_manifest("rs", "0.4.2", "rs-v0.4.2", 101)
        self.assert_manifest("flutter", "0.4.1", "v0.4.1", 100)
        self.assertEqual(self.snapshot("rs/appcast-rs-x86_64.xml"), "<rss>appcast-rs-x86_64.xml build 101</rss>\n")
        self.assertEqual(self.snapshot("flutter/appcast-arm64.xml"), "<rss>appcast-arm64.xml build 100</rss>\n")
        self.assertEqual(self.git(self.repository, "status", "--porcelain"), self.initial_status)
        self.assertEqual(
            self.git(self.remote, "ls-tree", "-r", "--name-only", feeds.FEEDS_REF).splitlines(),
            [
                "flutter/appcast-arm64.xml", "flutter/appcast-x86_64.xml", "flutter/latest.json",
                "rs/appcast-rs-arm64.xml", "rs/appcast-rs-x86_64.xml", "rs/latest.json",
            ],
        )

    def test_older_version_and_build_do_not_overwrite_newer_feeds(self):
        self.make_appcasts(100)
        self.publish("rust", "0.4.10", 100)
        tip = feeds.remote_tip(self.repository)

        self.make_appcasts(101)
        self.publish("rust", "0.4.9", 101)
        self.make_appcasts(99)
        self.publish("rust", "0.4.10", 99)
        self.assertEqual(feeds.remote_tip(self.repository), tip)

        self.make_appcasts(102)
        self.publish("rust", "0.4.10", 102)
        self.assert_manifest("rs", "0.4.10", "rs-v0.4.10", 102)

        self.make_appcasts(103)
        self.publish("all", "0.4.9", 103)
        self.assert_manifest("rs", "0.4.10", "rs-v0.4.10", 102)
        self.assert_manifest("flutter", "0.4.9", "v0.4.9", 103)

    def test_missing_appcast_or_wrong_tag_leaves_branch_unchanged(self):
        with self.assertRaises(FileNotFoundError):
            self.publish("all", "0.4.2", 100)
        with self.assertRaisesRegex(ValueError, "does not match"):
            feeds.publish(
                self.repository, "rust", "0.4.2", "v0.4.2", 100, self.artifacts,
                update_repository="example/nauterm", notes="",
            )
        self.assertIsNone(feeds.remote_tip(self.repository))

    def test_missing_package_digest_leaves_branch_unchanged(self):
        self.make_appcasts(100)
        self.make_packages("rust", "0.4.2", 100, self.artifacts)
        checksums = self.artifacts / "SHA256SUMS.txt"
        checksums.write_text("\n".join(checksums.read_text().splitlines()[1:]) + "\n")
        with self.assertRaisesRegex(ValueError, "Missing release checksum"):
            feeds.publish(
                self.repository, "rust", "0.4.2", "rs-v0.4.2", 100, self.artifacts,
                update_repository="example/nauterm", notes="",
            )
        self.assertIsNone(feeds.remote_tip(self.repository))

    def test_concurrent_publications_merge_channels(self):
        self.make_appcasts(100)
        race = threading.Barrier(2)
        lock = threading.Lock()
        original_git = feeds.git
        push_count = 0

        def git_with_race(repository, *args, **kwargs):
            nonlocal push_count
            if args[0] == "push":
                with lock:
                    push_count += 1
                    first_attempt = push_count <= 2
                if first_attempt:
                    race.wait(timeout=10)
            return original_git(repository, *args, **kwargs)

        with patch.object(feeds, "git", git_with_race), concurrent.futures.ThreadPoolExecutor() as executor:
            flutter = executor.submit(self.publish, "flutter", "0.4.2", 100)
            rs = executor.submit(self.publish, "rust", "0.4.3", 101)
            flutter.result(timeout=20)
            rs.result(timeout=20)

        self.assertEqual(push_count, 3)
        self.assert_manifest("flutter", "0.4.2", "flutter-v0.4.2", 100)
        self.assert_manifest("rs", "0.4.3", "rs-v0.4.3", 101)


if __name__ == "__main__":
    unittest.main()
