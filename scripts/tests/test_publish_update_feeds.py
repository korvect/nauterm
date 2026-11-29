import concurrent.futures
import json
from pathlib import Path
import subprocess
import tempfile
import threading
import unittest
from unittest.mock import patch

from scripts.ci import publish_update_feeds as feeds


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

    def publish(self, client, version, build, artifacts=None):
        tag = f"{feeds.TAG_PREFIX[client]}{version}"
        feeds.publish(self.repository, client, version, tag, build, artifacts or self.artifacts)

    def snapshot(self, path):
        return self.git(self.remote, "show", f"{feeds.FEEDS_REF}:{path}")

    def assert_pointer(self, channel, version, tag, build):
        self.assertEqual(
            json.loads(self.snapshot(f"{channel}/latest.json")),
            {"version": version, "tag": tag, "build": build},
        )

    def test_combined_and_single_publish_preserve_other_channel(self):
        self.make_appcasts(100)
        self.publish("all", "0.4.1", 100)
        self.assert_pointer("flutter", "0.4.1", "v0.4.1", 100)
        self.assert_pointer("rs", "0.4.1", "v0.4.1", 100)

        self.make_appcasts(101)
        self.publish("rust", "0.4.2", 101)
        self.assert_pointer("rs", "0.4.2", "rs-v0.4.2", 101)
        self.assert_pointer("flutter", "0.4.1", "v0.4.1", 100)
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
        self.assert_pointer("rs", "0.4.10", "rs-v0.4.10", 102)

        self.make_appcasts(103)
        self.publish("all", "0.4.9", 103)
        self.assert_pointer("rs", "0.4.10", "rs-v0.4.10", 102)
        self.assert_pointer("flutter", "0.4.9", "v0.4.9", 103)

    def test_missing_appcast_or_wrong_tag_leaves_branch_unchanged(self):
        with self.assertRaises(FileNotFoundError):
            self.publish("all", "0.4.2", 100)
        with self.assertRaisesRegex(ValueError, "does not match"):
            feeds.publish(self.repository, "rust", "0.4.2", "v0.4.2", 100, self.artifacts)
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
        self.assert_pointer("flutter", "0.4.2", "flutter-v0.4.2", 100)
        self.assert_pointer("rs", "0.4.3", "rs-v0.4.3", 101)


if __name__ == "__main__":
    unittest.main()
