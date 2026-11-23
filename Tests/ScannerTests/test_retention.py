import argparse
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE


class RetentionTests(unittest.TestCase):
    def artifact(self, root, name, hours, completed=True):
        path = root / (name + ".xctestproducts")
        path.mkdir(parents=True)
        (path / "payload").write_text("fixture")
        stamp = time.time() - hours * 3600
        os.utime(path, (stamp, stamp))
        if completed:
            marker = Path(str(path) + ENGINE.COMPLETION_SUFFIX)
            marker.write_text("done")
            os.utime(marker, (stamp, stamp))
        return path

    def candidates(self, home, keep=2, age=24):
        return [item for item in ENGINE.inspect_build_mcp(home, keep_latest=keep, minimum_age_hours=age)
                if ":test-products:" in item.id]

    def test_keeps_newest_completed_and_applies_age(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            self.artifact(root, "newest", 1)
            self.artifact(root, "second", 2)
            self.artifact(root, "recent", 20)
            old = self.artifact(root, "old", 48)
            self.artifact(root, "incomplete", 100, completed=False)
            self.assertEqual([item.path for item in self.candidates(home)], [str(old)])

    def test_retains_newest_even_when_all_are_old(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/XcodeBuildMCP/workspaces/demo/test-products"
            for name, age in [("one", 48), ("two", 72)]:
                self.artifact(root, name, age)
            self.assertEqual(self.candidates(home), [])

    def test_marker_symlink_and_recent_artifact_are_not_completed_candidates(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            path = self.artifact(root, "changed", 48)
            os.utime(path, None)
            other = self.artifact(root, "linked", 48, completed=False)
            Path(str(other) + ENGINE.COMPLETION_SUFFIX).symlink_to(Path(str(path) + ENGINE.COMPLETION_SUFFIX))
            self.assertEqual(self.candidates(home, keep=0, age=1), [])

    def test_unknown_sibling_prevents_whole_folder_cleanup(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            artifact = self.artifact(root, "old", 48)
            (root / "keep-personal-note").write_text("do not group")
            self.assertEqual([item.path for item in self.candidates(home, keep=0)], [str(artifact)])

    def test_live_policy_rejects_removed_newer_sibling_and_changed_marker(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo:branch/test-products"
            newer = self.artifact(root, "newer", 48)
            old = self.artifact(root, "old", 72)
            item = self.candidates(home, keep=1)[0].as_dict()
            payload = {"home": str(home), "cleanup_policy": {
                "keep_latest": 1, "minimum_age_hours": 24, "excluded_paths": []}}
            ENGINE.validate_policy_item(item, payload)
            marker = Path(str(newer) + ENGINE.COMPLETION_SUFFIX)
            marker.unlink()
            with self.assertRaisesRegex(RuntimeError, "retention or completion state changed"):
                ENGINE.validate_policy_item(item, payload)
            self.assertTrue(old.exists())

    def test_exclusions_use_component_boundaries_and_block_ancestors(self):
        exclusions = ["/Users/fixture/cache/keep"]
        for path in ["/Users/fixture/cache", "/Users/fixture/cache/keep", "/Users/fixture/cache/keep/file"]:
            self.assertTrue(ENGINE.path_is_excluded(path, exclusions))
        self.assertFalse(ENGINE.path_is_excluded("/Users/fixture/cache/keeper", exclusions))
        self.assertFalse(ENGINE.path_is_excluded(None, exclusions))
        with self.assertRaisesRegex(RuntimeError, "excluded folder"):
            ENGINE.validate_policy_item({"path": "/Users/fixture/cache"}, {"cleanup_policy": {"excluded_paths": exclusions}})

    def test_scheduled_audit_defers_before_discovery_when_tools_busy(self):
        args = argparse.Namespace(home=str(Path.home()), applications="/Applications", scan_root=[], require_idle=True)
        with mock.patch.object(ENGINE, "developer_tools_busy", return_value=True), \
             mock.patch.object(ENGINE, "installed_xcodes") as discover:
            with self.assertRaisesRegex(RuntimeError, "Scheduled check deferred"):
                ENGINE.audit(args)
            discover.assert_not_called()

    def test_policy_preserves_minimum_safety_floor(self):
        args = argparse.Namespace(test_products_keep_latest=-1, test_products_min_age_hours=-10, exclude_path=[])
        policy = ENGINE.cleanup_policy(args)
        self.assertEqual(policy["keep_latest"], 0)
        self.assertEqual(policy["minimum_age_hours"], 1)

    def test_idle_check_recognizes_beta_and_renamed_xcode(self):
        for command in ["/Applications/Xcode.app/Contents/MacOS/Xcode",
                        "/Applications/Xcode-beta.app/Contents/MacOS/Xcode",
                        "/Applications/Xcode 27.2.app/Contents/MacOS/Xcode",
                        "/Applications/Xcode-beta.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"]:
            with self.subTest(command=command), mock.patch.object(ENGINE, "run", return_value=
                    subprocess.CompletedProcess([], 0, stdout=command, stderr="")):
                self.assertTrue(ENGINE.developer_tools_busy())


if __name__ == "__main__":
    unittest.main()
