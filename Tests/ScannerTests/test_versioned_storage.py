"""Versioned cleanup authority: fixtures only; never inspect live Xcode or user data."""

import json
import os
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE
from cleanup_scanner import versioned_storage as storage


class VersionedStorageTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name).resolve()
        self.docs = self.home / storage.DOCUMENTATION
        self.logs = self.home / storage.DEVICE_LOGS
        self.support = self.home / "Library/Developer/Xcode/macOS DeviceSupport"
        self.trash = self.home / "Fixture Trash"
        self.current = {(16,)}
        for name, value in (("process_commands", ()), ("open_file_paths", set()),
                            ("current_xcode_versions", self.current)):
            patcher = mock.patch.object(ENGINE, name, return_value=value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def dirs(self, root, *names):
        for name in names:
            (root / name).mkdir(parents=True, exist_ok=True)

    def apply_rows(self, rows, *ids):
        audit = self.home / "fixture-audit.json"
        audit.write_text(json.dumps({"home": str(self.home), "candidates": [r.as_dict() for r in rows]}))
        args = ENGINE.build_parser().parse_args(["apply", "--audit-file", str(audit), "--ids", *ids,
                  "--confirm", ENGINE.CONFIRMATION_PHRASE, "--skip-busy", "--trash-dir", str(self.trash)])
        return ENGINE.apply_cleanup(args)

    def test_documentation_compares_versions_only_within_each_real_group(self):
        apple = self.docs / "com.apple.dt.Xcode"
        self.dirs(self.docs, "9.4", "10.1", "10.1.0", "15.0", "15.0.0", "16b", "99.1/7.0",
                  "Personal/9.0", "Personal/10.0")
        self.dirs(apple, "9.4", "15.0", "16.0", "16.00.0", "Custom")
        self.dirs(self.docs / "com.apple.dt.Other", "8.0")
        (self.docs / "99.0").symlink_to(self.home)
        (self.docs / "com.apple.dt.Alias").symlink_to(apple)
        (apple / "Current").symlink_to("9.4")
        rows = ENGINE.inspect_documentation(self.home)
        self.assertEqual({r.id for r in rows}, {"documentation:9.4", "documentation:com.apple.dt.Xcode/15.0"})
        self.assertTrue(all(r.risk == "regenerable" and r.action == "trash-path" for r in rows))
        selected = "documentation:com.apple.dt.Xcode/15.0"
        receipt = self.apply_rows(rows, selected)
        self.assertIsNone(receipt["failure"])
        self.assertEqual([r["id"] for r in receipt["results"]], [selected])
        self.assertTrue((self.trash / "15.0").is_dir())
        self.assertFalse((apple / "15.0").exists())
        self.assertTrue(all(p.is_dir() for p in (self.docs / "9.4", self.docs / "15.0",
                                                  apple / "16.0", apple / "9.4", apple / "Custom")))

    def test_no_documentation_action_after_newer_sibling_removed_or_redirected(self):
        self.dirs(self.docs, "9.4", "15.0")
        rows = ENGINE.inspect_documentation(self.home)
        newer = self.docs / "15.0"
        newer.rmdir()
        newer.symlink_to(self.home)
        receipt = self.apply_rows(rows, rows[0].id)
        self.assertIn("no longer eligible", receipt["failure"])
        self.assertFalse(receipt["results"])
        self.assertTrue((self.docs / "9.4").is_dir())

    def test_stale_and_ambiguous_history_is_manual_only_and_current_newest_unknown_stay(self):
        self.dirs(self.logs, "iOS Device Logs 18.0", "Device Logs 16.0", "My Device 14.0",
                  "Xcode 18.0.0", "iOS Device Logs 15.0 (14.0)", "Crashpoints 17.0")
        for name in ("Device Logs 9.4.db", "Device Logs 15.0.db", "Device Logs 15.0.db-wal",
                     "Current", "Phone 12.sqlite", "Xcode 21.0.notes"):
            (self.logs / name).write_text("fixture history")
        (self.logs / "Xcode 99.0").symlink_to(self.home)
        (self.logs / "Latest").symlink_to("Crashpoints 17.0")
        rows = ENGINE.inspect_logs(self.home)
        self.assertNotIn(str(self.logs), [r.path for r in rows])
        actions = [row for row in rows if row.action == "trash-path"]
        self.assertEqual([(Path(r.path).name, r.risk) for r in actions], [("Device Logs 9.4.db", "destructive")])
        receipt = self.apply_rows(rows, actions[0].id)
        self.assertIsNone(receipt["failure"])
        self.assertEqual((self.trash / "Device Logs 9.4.db").read_text(), "fixture history")
        self.assertTrue(all(Path(r.path).exists() for r in rows if r not in actions))
        self.assertTrue((self.logs / "Xcode 99.0").is_symlink())

    def test_log_sidecars_policy_changes_and_changed_current_prevent_move(self):
        self.dirs(self.logs, "Device Logs 17.0")
        old = self.logs / "Device Logs 15.0.db"
        old.write_text("unchanged primary")
        rows = ENGINE.inspect_logs(self.home)
        row = next(r for r in rows if r.path == str(old))
        for suffix in ("-journal", "-shm", "-wal"):
            with self.subTest(suffix=suffix):
                sidecar = Path(str(old) + suffix)
                sidecar.touch()
                receipt = self.apply_rows(rows, row.id)
                self.assertIn("no longer eligible", receipt["failure"])
                self.assertTrue(old.is_file())
                self.assertFalse(self.trash.exists())
                sidecar.unlink()
        self.current.clear()
        self.assertTrue(all(r.action == "report-only" for r in ENGINE.inspect_logs(self.home)))
        self.current.add((15, 0, 2))
        self.assertIn("no longer eligible", self.apply_rows(rows, row.id)["failure"])
        self.assertTrue(old.is_file())

    def test_late_eligibility_changes_block_the_move_after_successful_preflight(self):
        self.dirs(self.logs, "Device Logs 17.0")
        old = self.logs / "Device Logs 15.0.db"
        old.touch()
        self.dirs(self.docs, "15.0", "17.0")
        rows = ENGINE.inspect_logs(self.home) + ENGINE.inspect_documentation(self.home)
        changes = ((old, Path(str(old) + "-wal").touch),
                   (self.docs / "15.0", (self.docs / "17.0").rmdir))
        for path, change in changes:
            with self.subTest(path=path):
                def reprobe():
                    yield set()  # All identities and sibling policies passed preflight.
                    change()
                    yield set()
                row = next(r for r in rows if r.path == str(path))
                with mock.patch.object(ENGINE, "open_file_paths", side_effect=reprobe()):
                    receipt = self.apply_rows(rows, row.id)
                self.assertIn("no longer eligible", receipt["failure"])
                self.assertEqual(receipt["results"], [])
                self.assertTrue(path.exists())
                self.assertFalse(self.trash.exists())

    def test_legacy_whole_log_root_and_documentation_group_audit_refused(self):
        group = self.docs / "com.apple.dt.Xcode"
        self.dirs(group, "15.0", "16.0")
        self.dirs(self.logs, "Device Logs 15.0", "Device Logs 16.0")
        for old_id, path in (("logs:ios-device-logs", self.logs), ("documentation:com.apple.dt.Xcode", group)):
            with self.subTest(old_id=old_id):
                row = ENGINE.candidate_for_path(candidate_id=old_id, category="Cache", label="legacy",
                    path=path, risk="regenerable", action="trash-path", reason="old audit", evidence=[],
                    regeneration_cost="")
                receipt = self.apply_rows([row], old_id)
                self.assertIn("no longer eligible", receipt["failure"])
                self.assertEqual(receipt["results"], [])
                self.assertTrue(path.exists())
                self.assertFalse(self.trash.exists())

    def test_macos_symbols_are_grouped_by_model_and_variant_and_rechecked_at_apply(self):
        self.dirs(self.support, "9.4", "15.0", "15.0.0", "Personal Symbols",
                  "Mac14,7 14.0 (A) arm64", "Mac14,7 15.0 (B) arm64", "Mac14,7 13.0 (X) universal")
        (self.support / "99.0").symlink_to(self.home)
        rows = ENGINE.inspect_device_support(self.home, model_names={})
        old = {Path(r.path).name: r for r in rows if r.action == "trash-path"}
        self.assertEqual(set(old), {"9.4", "Mac14,7 14.0 (A) arm64"})
        self.assertTrue(all(r.risk == "destructive" for r in old.values()))
        self.assertTrue(all(r.action == "report-only" for r in rows if r not in old.values()))
        (self.support / "Mac14,7 15.0 (B) arm64").rmdir()
        self.assertIn("no longer eligible", self.apply_rows(rows, old["Mac14,7 14.0 (A) arm64"].id)["failure"])
        self.assertTrue((self.support / "Mac14,7 14.0 (A) arm64").is_dir())
        receipt = self.apply_rows(rows, old["9.4"].id)
        self.assertIsNone(receipt["failure"])
        self.assertTrue((self.trash / "9.4").exists())
        self.assertTrue((self.support / "15.0.0").exists())

    def test_unreadable_or_oversize_sibling_inventory_cannot_authorize(self):
        self.dirs(self.docs, "9.4", "15.0")
        with mock.patch.object(Path, "iterdir", side_effect=PermissionError):
            self.assertFalse(ENGINE.inspect_documentation(self.home))
        with mock.patch.object(storage, "MAX_ENTRIES", 1):
            self.assertFalse(ENGINE.inspect_documentation(self.home))


class CurrentLogVersionTests(unittest.TestCase):
    def test_current_toolchains_verified_from_identified_xcode_bundles_only(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for app, release in (("Xcode", "15.0.0"), ("Beta", "16.2")):
                contents = root / (app + ".app") / "Contents"
                (contents / "Developer").mkdir(parents=True)
                (contents / "Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleShortVersionString": release}))
            cli = mock.Mock(returncode=0, stdout=str(root / "Xcode.app/Contents/Developer"))
            with mock.patch.object(ENGINE, "run", return_value=cli) as run, \
                 mock.patch.dict(os.environ, {"DEVELOPER_DIR": str(root / "Beta.app/Contents/Developer")}):
                self.assertEqual(ENGINE.current_xcode_versions(), {(15,), (16, 2)})
                self.assertNotIn("DEVELOPER_DIR", run.call_args.kwargs["env"])
                (root / "Beta.app/Contents/Info.plist").write_text("<broken>")
                self.assertEqual(ENGINE.current_xcode_versions(), set())


if __name__ == "__main__":
    unittest.main()
