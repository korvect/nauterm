import unittest

from scripts.ci.release_metadata import release_plan


class ReleasePlanTest(unittest.TestCase):
    def test_tags_select_the_client_and_exact_title(self):
        versions = {"flutter": "0.4.2", "rust": "0.4.2"}
        for tag, client, title in (
            ("v0.4.2", "all", "Nauterm 0.4.2"),
            ("flutter-v0.4.2", "flutter", "Nauterm 0.4.2 (Flutter)"),
            ("rs-v0.4.2", "rust", "Nauterm RS 0.4.2"),
        ):
            with self.subTest(tag=tag):
                plan = release_plan(versions, "all", tag)
                self.assertEqual((plan["client"], plan["title"]), (client, title))
                self.assertEqual(plan["version"], "0.4.2")
                self.assertEqual(plan["publish"], "true")

    def test_independent_versions_are_allowed_for_single_client_releases(self):
        versions = {"flutter": "0.4.1", "rust": "0.4.2"}
        flutter = release_plan(versions, "all", "flutter-v0.4.1")
        rust = release_plan(versions, "all", "rs-v0.4.2")
        self.assertEqual(flutter["title"], "Nauterm 0.4.1 (Flutter)")
        self.assertEqual(rust["title"], "Nauterm RS 0.4.2")
        with self.assertRaisesRegex(ValueError, "expects flutter 0.4.2"):
            release_plan(versions, "all", "v0.4.2")
        with self.assertRaisesRegex(ValueError, "expects rust 0.4.1"):
            release_plan(versions, "all", "rs-v0.4.1")

    def test_manual_partial_builds_do_not_publish(self):
        versions = {"flutter": "0.4.2", "rust": "0.4.2"}
        for tag in (None, "v0.4.2"):
            self.assertEqual(release_plan(versions, "rust", tag)["publish"], "false")
        with self.assertRaisesRegex(ValueError, "outside the scope"):
            release_plan(versions, "flutter", "rs-v0.4.2")

    def test_prerelease_and_invalid_aliases(self):
        versions = {"flutter": "0.4.2", "rust": "0.4.2-rc.1"}
        plan = release_plan(versions, "all", "rs-v0.4.2-rc.1")
        self.assertEqual(plan["prerelease"], "true")
        for tag in ("rust-v0.4.2", "rs-0.4.2", "rs-v0.4", "vnext"):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                release_plan(versions, "all", tag)


if __name__ == "__main__":
    unittest.main()
