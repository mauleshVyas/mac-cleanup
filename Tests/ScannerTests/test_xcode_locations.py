"""Only temporary fixture homes and fixture Trash are used in these tests."""

import json
import os
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE


class XcodeLocationTests(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.home = Path(fixture.name).resolve()
        self.standard = self.home / "Library/Developer/Xcode/DerivedData"
        self.custom = self.home / "External Build Cache"
        self.archives = self.home / "Build Archives"
        self.project = self.home / "App.xcodeproj"
        for folder in (self.standard, self.custom, self.archives, self.project):
            folder.mkdir(parents=True)
        self.policy = {"derived_data_root": str(self.custom), "archives_root": str(self.archives)}
        for key, value in (("open_file_paths", set()), ("process_commands", ())):
            patcher = mock.patch.object(ENGINE, key, return_value=value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def product(self, root, name="App-hash", workspace=None):
        path = root / name
        (path / "Build").mkdir(parents=True)
        (path / "info.plist").write_bytes(plistlib.dumps({"WorkspacePath": str(workspace or self.project)}))
        return path

    def archive(self, day, build, name="Demo", distributed=False):
        archive = self.archives / day / (name + ".xcarchive")
        (archive / "Products").mkdir(parents=True)
        info = {"Name": name, "ApplicationProperties": {"CFBundleIdentifier": "test.app",
                "CFBundleShortVersionString": "1", "CFBundleVersion": str(build)}}
        if distributed:
            info["Distributions"] = [{"destination": "test"}]
        (archive / "Info.plist").write_bytes(plistlib.dumps(info))
        return archive

    def apply(self, candidate):
        audit = self.home / "audit.json"
        audit.write_text(json.dumps({"home": str(self.home), "cleanup_policy": self.policy,
                                     "candidates": [candidate.as_dict()]}))
        args = ENGINE.build_parser().parse_args(["apply", "--audit-file", str(audit), "--ids", candidate.id,
                    "--confirm", ENGINE.CONFIRMATION_PHRASE, "--skip-busy", "--trash-dir", str(self.home / "Trash")])
        return ENGINE.apply_cleanup(args)

    def test_same_named_projects_keep_distinct_ids_and_only_reviewed_path_moves(self):
        default_path = self.product(self.standard)
        custom_path = self.product(self.custom)
        first, = ENGINE.inspect_derived_data(self.home)
        second, = ENGINE.inspect_derived_data(self.home, self.custom)
        self.assertNotEqual(first.id, second.id)
        self.assertEqual((second.risk, second.action), ("destructive", "trash-path"))
        self.assertIsNone(self.apply(second)["failure"])
        self.assertFalse(custom_path.exists())
        self.assertTrue((self.home / "Trash" / custom_path.name / "info.plist").is_file())
        self.assertTrue(default_path.is_dir() and self.project.is_dir() and self.custom.is_dir())

    def test_workspaces_busy_or_reappearing_are_not_removed(self):
        path = self.product(self.standard)
        row, = ENGINE.inspect_derived_data(self.home)
        with mock.patch.object(ENGINE, "developer_tools_busy", return_value=True):
            self.assertEqual(len(self.apply(row)["skipped"]), 1)
        self.assertTrue(path.exists())
        self.project.rmdir()
        old, = ENGINE.inspect_derived_data(self.home)
        self.project.mkdir()
        self.assertIsNotNone(self.apply(old)["failure"])
        self.assertTrue(path.exists())

    def test_custom_location_does_not_turn_personal_folders_into_candidates(self):
        path = self.product(self.custom)
        (path / "personal.txt").write_text("keep")
        (self.custom / "Personal" / "Logs").mkdir(parents=True)
        self.product(self.custom, "ModuleCache.noindex")
        (self.custom / "Symlink").symlink_to(path)
        self.assertEqual(ENGINE.inspect_derived_data(self.home, self.custom), [])

    def test_same_path_reassigned_to_another_workspace_requires_new_review(self):
        path = self.product(self.custom)
        row, = ENGINE.inspect_derived_data(self.home, self.custom)
        other = self.home / "Alt.xcodeproj"
        other.mkdir()
        (path / "info.plist").write_bytes(plistlib.dumps({"WorkspacePath": str(other)}))
        self.assertIsNotNone(self.apply(row)["failure"])
        self.assertTrue(path.exists())

    def test_unsafe_or_overlapping_roots_rejected_default_deduplicated(self):
        (self.home / "link").symlink_to(self.custom)
        for bad in (self.home, self.home / "Documents", self.standard.parent,
                    self.home / "link", self.project, self.home / "missing"):
            with self.subTest(bad=bad), self.assertRaises(RuntimeError):
                ENGINE.xcode_roots(self.home, str(bad))
        with self.assertRaises(RuntimeError):
            ENGINE.xcode_roots(self.home, str(self.custom), str(self.custom))
        self.assertEqual(ENGINE.xcode_roots(self.home, str(self.standard))["derived"], [self.standard])

    def test_overlap_check_only_resolves_when_needed_and_fails_closed(self):
        defaults = ENGINE.xcode_roots(self.home)
        custom = ENGINE.xcode_roots(self.home, archives=str(self.archives))
        with mock.patch.object(Path, "resolve", side_effect=OSError("cannot resolve")) as resolve:
            self.assertFalse(ENGINE.crosses_xcode_root(self.project, "cache:test", defaults))
            resolve.assert_not_called()
            self.assertTrue(ENGINE.crosses_xcode_root(self.project, "cache:test", custom))

    def test_broader_cache_cannot_claim_a_custom_archive_or_its_children(self):
        cache = self.home / "Library/Caches/Homebrew"
        root = cache / "PrivateArchives"
        root.mkdir(parents=True)
        settings = {"archives_root": str(root)}
        locations = ENGINE.xcode_roots(self.home, archives=str(root))
        for path in [cache, root, root / "2026-01-01/One.xcarchive"]:
            with self.subTest(path=path):
                self.assertTrue(ENGINE.crosses_xcode_root(str(path), "cache:homebrew", locations))
                fake = {"id": "cache:homebrew", "path": str(path)}
                with self.assertRaisesRegex(RuntimeError, "overlaps"):
                    ENGINE.validate_policy_item(fake, {"cleanup_policy": settings, "home": str(self.home)})

    def test_malformed_or_special_metadata_is_not_a_project(self):
        path = self.product(self.custom)
        meta = path / "info.plist"
        meta.write_bytes(b"<?xml version='1.0'?><plist><dict>")
        self.assertEqual(ENGINE.inspect_derived_data(self.home, self.custom), [])
        meta.unlink()
        os.mkfifo(meta)
        self.assertEqual(ENGINE.safe_plist(meta), {})
        meta.unlink()
        meta.symlink_to(self.home / "other.plist")
        self.assertEqual(ENGINE.inspect_derived_data(self.home, self.custom), [])

    def test_foreign_owned_custom_child_is_not_a_cleanup_target(self):
        self.product(self.custom)
        self.archive("2026-01-01", 1)
        self.archive("2026-01-02", 2)
        with mock.patch.object(ENGINE.os, "getuid", return_value=os.getuid() + 1):
            self.assertEqual(ENGINE.inspect_derived_data(self.home, self.custom), [])
            self.assertTrue(all(r.action == "report-only" for r in ENGINE.inspect_archives(self.home, self.archives)))

    def test_archive_retains_distributed_unknown_newest_and_ties(self):
        old = self.archive("2026-01-01", 1)
        uploaded = self.archive("2026-01-02", 2, distributed=True)
        new = self.archive("2026-01-03", 3)
        tied = self.archive("2026-01-04", 3)
        unknown = self.archive("2026-01-05", 4)
        (unknown / "Info.plist").write_bytes(plistlib.dumps({"Name": "Bad"}))
        by_path = {r.path: r for r in ENGINE.inspect_archives(self.home, self.archives)}
        self.assertEqual({p for p,r in by_path.items() if r.action == "trash-path"}, {str(old)})
        self.assertTrue(all(by_path[str(p)].risk == "preserve" for p in (uploaded, new, tied, unknown)))
        self.assertIsNone(self.apply(by_path[str(old)])["failure"])

    def test_archive_sibling_evidence_is_rechecked_before_move(self):
        old = self.archive("2026-01-01", 1)
        newer = self.archive("2026-01-02", 2)
        row, = (r for r in ENGINE.inspect_archives(self.home, self.archives) if r.action == "trash-path")
        newer.rename(self.home / "Elsewhere.xcarchive")
        self.assertIsNotNone(self.apply(row)["failure"])
        self.assertTrue(old.exists())

    def test_equivalent_archive_version_spellings_do_not_supersede_a_higher_build(self):
        higher = self.archive("2026-01-01", 12)
        lower = self.archive("2026-01-02", 9)
        meta = lower / "Info.plist"
        info = plistlib.loads(meta.read_bytes())
        info["ApplicationProperties"]["CFBundleShortVersionString"] = "1.0.0"
        meta.write_bytes(plistlib.dumps(info))
        by_path = {r.path: r for r in ENGINE.inspect_archives(self.home, self.archives)}
        self.assertEqual(by_path[str(higher)].action, "report-only")
        self.assertEqual(by_path[str(lower)].action, "trash-path")
