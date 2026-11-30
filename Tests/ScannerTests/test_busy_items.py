import contextlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE


class BusyItemTests(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.object(ENGINE, "process_commands", return_value=())
        patcher.start()
        self.addCleanup(patcher.stop)

    def candidate(self, path, *, item_id=None, risk="regenerable", action="trash-path"):
        return ENGINE.candidate_for_path(
            candidate_id=item_id or path.name, category="Fixture cache", label=path.name,
            path=path, risk=risk, action=action, reason="Fixture", evidence=[], regeneration_cost="Fixture",
            measured_size=path.stat().st_size if path.is_file() else None,
        )

    def fixtures(self, root, names=("one", "two", "three"), *, skip_busy=True):
        paths = [root / name for name in names]
        for path in paths:
            path.write_text("fixture")
        items = [self.candidate(path).as_dict() for path in paths]
        audit = root / "audit.json"
        audit.write_text(json.dumps({"home": str(root), "candidates": items}))
        args = ENGINE.build_parser().parse_args([
            "apply", "--audit-file", str(audit), "--ids", *names,
            "--confirm", ENGINE.CONFIRMATION_PHRASE, "--trash-dir", str(root / "Trash"),
            *(["--skip-busy"] if skip_busy else []),
        ])
        return paths, items, args

    def assert_partition(self, result, approved):
        resolved = [item["id"] for item in result["results"]]
        resolved += [item["id"] for item in result["skipped"]]
        resolved += result["not_attempted_ids"]
        self.assertCountEqual(resolved, approved)
        self.assertEqual(len(resolved), len(set(resolved)))

    def audit_diagnostics(self, home, open_paths):
        suppressed = ["installed_xcodes", "runtime_inventory", "inspect_known_caches", "inspect_user_logs",
            "inspect_old_installers", "inspect_large_files", "inspect_installed_apps", "inspect_large_support_data",
            "inspect_protected_personal_data", "inspect_user_trash", "inspect_derived_data", "inspect_documentation",
            "inspect_simulators", "inspect_runtimes", "inspect_orphan_runtime_volumes", "inspect_dyld_caches",
            "inspect_managed_components", "inspect_xcodes", "inspect_archives", "inspect_device_support",
            "inspect_xctest_devices", "inspect_legacy_docsets", "inspect_cocoapods", "inspect_codex_storage",
            "inspect_project_builds", "inspect_build_mcp", "storage_measurements"]
        args = ENGINE.build_parser().parse_args(["audit", "--home", str(home),
                                                "--applications", str(home / "Applications")])
        with contextlib.ExitStack() as stack:
            for name in suppressed:
                stack.enter_context(mock.patch.object(ENGINE, name, return_value=[]))
            stack.enter_context(mock.patch.object(ENGINE, "open_file_paths", return_value=open_paths))
            return ENGINE.audit(args)

    def test_diagnostic_open_descendant_is_protected_in_full_audit(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            logs = home / "Library/Logs/CoreSimulator"
            logs.mkdir(parents=True)
            log = logs / "device/service.log"
            log.parent.mkdir()
            with log.open("w") as writer:
                writer.write("live diagnostic")
                writer.flush()
                payload = self.audit_diagnostics(home, {str(log)})
            candidate = payload["candidates"][0]
            self.assertEqual(candidate["id"], "logs:coresimulator-logs")
            self.assertEqual(candidate["action"], "report-only")
            self.assertEqual(candidate["risk"], "preserve")
            self.assertEqual(candidate["blocker"], "open-log")
            self.assertEqual(payload["actionable_bytes"], 0)
            self.assertEqual(payload["scan_issues"][0]["group"], "logs")
            self.assertTrue(log.exists())

    def test_unknown_open_or_process_inspection_protects_diagnostics(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/Xcode/iOS Device Logs"
            older = root / "Device Logs 15.0"
            older.mkdir(parents=True)
            (root / "Device Logs 16.0").mkdir()
            for open_paths, commands in [(None, ()), (set(), None)]:
                with self.subTest(open_paths=open_paths, commands=commands), mock.patch.object(
                    ENGINE, "process_commands", return_value=commands
                ), mock.patch.object(ENGINE, "current_xcode_versions", return_value={(16,)}):
                    candidates = self.audit_diagnostics(home, open_paths)["candidates"]
                    candidate = next(row for row in candidates if row["path"] == str(older))
                    self.assertEqual(candidate["action"], "report-only")
                    self.assertEqual(candidate["reason"], ENGINE.PolicyMessages.INSPECTION_UNAVAILABLE)

    def test_generic_guard_never_promotes_risky_or_protected_items(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, _ = self.fixtures(root)
            safe = self.candidate(paths[0])
            risky = self.candidate(paths[1], risk="destructive")
            protected = self.candidate(paths[2], risk="preserve", action="report-only")
            ENGINE.protect_busy_candidates([safe, risky, protected], {str(paths[0])})
            self.assertEqual((safe.action, safe.risk, safe.blocker), ("report-only", "preserve", "open-path"))
            self.assertEqual((risky.action, risky.risk), ("trash-path", "destructive"))
            self.assertEqual((protected.action, protected.risk, protected.reason), ("report-only", "preserve", "Fixture"))

    def test_path_matching_requires_component_boundaries(self):
        root = Path("/private/tmp/cache")
        self.assertFalse(ENGINE.path_has_open_handle(root, {"/private/tmp/cache-old/file"}))
        self.assertTrue(ENGINE.path_has_open_handle(root, {"/private/tmp/cache/file"}))
        for command, expected in [("tool /private/tmp/cache-old/file", False),
                                  ("tool /private/tmp/cache/file", True),
                                  ("tool --path=/private/tmp/cache", True),
                                  ("tool /prefix/private/tmp/cache/file", False)]:
            with self.subTest(command=command), mock.patch.object(ENGINE, "process_commands", return_value=(command,)):
                self.assertEqual(ENGINE.process_uses_path(root), expected)

    def test_logs_recheck_includes_both_diagnostic_locations(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            paths = [home / "Library/Logs/CoreSimulator", home / "Library/Developer/Xcode/iOS Device Logs/Device Logs 15.0"]
            for path in paths:
                path.mkdir(parents=True)
            (paths[1].parent / "Device Logs 16.0").mkdir()
            args = ENGINE.build_parser().parse_args(["audit", "--home", str(home), "--recheck-group", "logs"])
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(path / "active.log") for path in paths}), \
                 mock.patch.object(ENGINE, "current_xcode_versions", return_value={(16,)}):
                result = ENGINE.audit(args)
            self.assertEqual({i["candidate_id"] for i in result["scan_issues"]},
                             {"logs:coresimulator-logs", "logs:ios-device-logs:Device Logs 15.0"})
            self.assertNotIn("candidates", result)

    def test_generic_path_recheck_is_scoped_and_never_authorizes_cleanup(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            path = home / "cache"
            path.mkdir()
            args = ENGINE.build_parser().parse_args(["audit", "--home", str(home), "--recheck-group", "paths",
                                                    "--recheck-path", str(path)])
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(path / "live")}), mock.patch.object(
                ENGINE, "installed_xcodes", side_effect=AssertionError("full scan")
            ):
                result = ENGINE.audit(args)
            self.assertEqual(result["scan_issues"][0]["group"], "paths")
            self.assertNotIn("candidates", result)
            (home / "alias").symlink_to(path)
            for invalid in [home, Path("/"), home / "alias", home / "alias/child"]:
                args.recheck_path = str(invalid)
                with self.assertRaisesRegex(RuntimeError, "scoped read-only"):
                    ENGINE.audit(args)

    def test_late_busy_item_is_skipped_and_other_approved_items_move(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=[set(), set(), {str(paths[1])}, set()]):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual([i["id"] for i in result["results"]], ["one", "three"])
            self.assertEqual(result["skipped"], [{"id": "two", "label": "two", "path": str(paths[1]),
                                                "kind": "busy", "reason": ENGINE.PolicyMessages.BUSY_PATH.format(path=paths[1])}])
            self.assertIsNone(result["failure"])
            self.assertTrue(paths[1].exists())
            self.assertFalse(paths[0].exists())
            self.assertFalse(paths[2].exists())
            self.assert_partition(result, args.ids)

    def test_missing_or_unverified_path_recheck_does_not_claim_idle(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            path = home / "cache"
            args = ENGINE.build_parser().parse_args(["audit", "--home", str(home), "--recheck-group", "paths",
                                                    "--recheck-path", str(path)])
            missing = ENGINE.audit(args)
            self.assertEqual(missing["scan_issues"][0]["group"], "paths")
            path.mkdir()
            with mock.patch.object(ENGINE, "open_file_paths", return_value=None):
                unknown = ENGINE.audit(args)
            self.assertEqual(unknown["scan_issues"][0]["kind"], "open-path")
            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()):
                idle = ENGINE.audit(args)
            self.assertEqual(idle["scan_issues"], [])
            self.assertNotIn("candidates", idle)

    def test_all_busy_items_remain_untouched_and_are_not_retried(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=[{str(p) for p in paths}, set()]) as probe, \
                 mock.patch.object(ENGINE, "apply_item", side_effect=AssertionError("must not move")):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual(probe.call_count, 1)
            self.assertEqual(result["results"], [])
            self.assertEqual(len(result["skipped"]), 3)
            self.assertIsNone(result["failure"])
            self.assertTrue(all(p.exists() for p in paths))
            self.assertFalse((root / "Trash").exists())
            self.assert_partition(result, args.ids)

    def test_all_late_busy_items_are_skipped_without_deletion(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=[set(), *[{str(p)} for p in paths]]):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual(result["results"], [])
            self.assertEqual(len(result["skipped"]), 3)
            self.assertTrue(all(p.exists() for p in paths))
            self.assert_partition(result, args.ids)

    def test_tamper_among_busy_selection_blocks_entire_batch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            paths[1].write_text("tampered contents")
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(p) for p in paths}) as probe:
                result = ENGINE.apply_cleanup(args)
            probe.assert_not_called()
            self.assertIn("identity or contents changed", result["failure"])
            self.assertEqual(result["skipped"], [])
            self.assertEqual(result["results"], [])
            self.assertTrue(all(p.exists() for p in paths))
            self.assert_partition(result, args.ids)

    def test_policy_violation_among_busy_selection_blocks_all(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, items, args = self.fixtures(root)
            Path(args.audit_file).write_text(json.dumps({"candidates": items, "cleanup_policy": {
                "excluded_paths": [str(paths[1])], "keep_latest": 0, "minimum_age_hours": 1,
            }}))
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(paths[0])}) as probe:
                result = ENGINE.apply_cleanup(args)
            probe.assert_not_called()
            self.assertIn("excluded folder", result["failure"])
            self.assertEqual(result["results"], [])
            self.assertTrue(all(p.exists() for p in paths))
            self.assert_partition(result, args.ids)

    def test_redirected_busy_path_is_a_fatal_identity_error(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            relocated = root / "relocated"
            paths[1].rename(relocated)
            paths[1].symlink_to(relocated)
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(relocated)}) as probe:
                result = ENGINE.apply_cleanup(args)
            probe.assert_not_called()
            self.assertIn("path was redirected", result["failure"])
            self.assertEqual(result["skipped"], [])
            self.assertEqual(result["results"], [])
            self.assertTrue(relocated.exists())
            self.assertTrue(all(p.exists() for p in paths))
            self.assert_partition(result, args.ids)

    def test_unknown_preflight_inspection_is_fatal_not_skipped(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            for open_paths, commands, message in [(None, (), "open file handles"), (set(), None, "running processes")]:
                with self.subTest(message=message), mock.patch.object(ENGINE, "open_file_paths", return_value=open_paths), \
                     mock.patch.object(ENGINE, "process_commands", return_value=commands):
                    result = ENGINE.apply_cleanup(args)
                self.assertIn(message, result["failure"])
                self.assertEqual(result["skipped"], [])
                self.assertEqual(result["results"], [])
                self.assertTrue(all(p.exists() for p in paths))
                self.assert_partition(result, args.ids)

    def test_late_unknown_inspection_preserves_receipts_and_stops_rest(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=[set(), set(), None]):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual([i["id"] for i in result["results"]], ["one"])
            self.assertIn("open file handles", result["failure"])
            self.assertEqual(result["not_attempted_ids"], ["two", "three"])
            self.assertTrue((root / "Trash/one").exists())
            self.assertTrue(all(p.exists() for p in paths[1:]))
            self.assert_partition(result, args.ids)

    def test_late_fatal_error_keeps_skips_receipts_and_unresolved_ids(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root, ("one", "two", "three", "four"))
            move = ENGINE.trash

            def fail_third(path, trash_root):
                if path == paths[2]:
                    raise OSError("fixture move failure")
                return move(path, trash_root)

            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(paths[1])}), \
                 mock.patch.object(ENGINE, "trash", side_effect=fail_third):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual([i["id"] for i in result["results"]], ["one"])
            self.assertEqual([i["id"] for i in result["skipped"]], ["two"])
            self.assertEqual(result["not_attempted_ids"], ["three", "four"])
            self.assertIn("fixture move failure", result["failure"])
            self.assertTrue(all(p.exists() for p in paths[1:]))
            self.assert_partition(result, args.ids)

    def test_active_owner_is_skipped_but_unknown_owner_state_is_not(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root, ("cache:chrome",))
            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()), \
                 mock.patch.object(ENGINE, "any_process_matches", return_value=True):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual(result["results"], [])
            self.assertIn("owner", result["skipped"][0]["reason"])
            self.assertTrue(paths[0].exists())
            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()), \
                 mock.patch.object(ENGINE, "process_commands", return_value=None):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual(result["skipped"], [])
            self.assertIn("running processes", result["failure"])

    def test_default_cli_still_fails_fast_for_busy_preflight(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root, skip_busy=False)
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(paths[1])}):
                with self.assertRaises(ENGINE.BusyCandidateError):
                    ENGINE.apply_cleanup(args)
            self.assertTrue(all(p.exists() for p in paths))

    def test_busy_simctl_item_is_not_skipped_and_nothing_moves(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, items, args = self.fixtures(root)
            items[1].update(action="simctl-delete-device", identifier="device-fixture")
            Path(args.audit_file).write_text(json.dumps({"candidates": items}))
            args.confirm_irreversible = ENGINE.IRREVERSIBLE_PHRASE
            with mock.patch.object(ENGINE, "open_file_paths", return_value={str(paths[1])}), \
                 mock.patch.object(ENGINE, "apply_item", side_effect=AssertionError("must not move")):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual(result["skipped"], [])
            self.assertEqual(result["results"], [])
            self.assertIn("running process", result["failure"])
            self.assertTrue(all(p.exists() for p in paths))
            self.assert_partition(result, args.ids)

    def test_only_exact_approved_ids_move_and_duplicates_are_deduplicated(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            args.ids = ["two", "two"]
            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()):
                result = ENGINE.apply_cleanup(args)
            self.assertEqual([i["id"] for i in result["results"]], ["two"])
            self.assertTrue(paths[0].exists())
            self.assertTrue(paths[2].exists())
            self.assert_partition(result, ["two"])

    def test_selection_authority_errors_are_not_downgraded_to_skips(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, items, args = self.fixtures(root)
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=AssertionError("must not inspect")):
                args.ids = ["*"]
                with self.assertRaisesRegex(RuntimeError, "Unknown candidate IDs"):
                    ENGINE.apply_cleanup(args)
                args.ids = ["one"]
                items[0]["risk"] = "preserve"
                Path(args.audit_file).write_text(json.dumps({"candidates": items}))
                with self.assertRaisesRegex(RuntimeError, "Report-only candidates"):
                    ENGINE.apply_cleanup(args)
            self.assertTrue(all(p.exists() for p in paths))

    def test_skip_mode_does_not_supply_confirmation_or_simulator_authority(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, items, args = self.fixtures(root)
            args.confirm = "not-approved"
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=AssertionError("must not inspect")):
                with self.assertRaisesRegex(RuntimeError, "Explicit confirmation"):
                    ENGINE.apply_cleanup(args)
                args.confirm = ENGINE.CONFIRMATION_PHRASE
                items[0].update(action="simctl-delete-device", identifier="fixture")
                Path(args.audit_file).write_text(json.dumps({"candidates": items}))
                with self.assertRaisesRegex(RuntimeError, "separate irreversible confirmation"):
                    ENGINE.apply_cleanup(args)
            self.assertTrue(all(p.exists() for p in paths))

    def test_cli_writes_structured_preflight_failure_and_successful_skip_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths, _, args = self.fixtures(root)
            output = root / "result.json"
            argv = ["scanner", "apply", "--audit-file", args.audit_file, "--ids", *args.ids,
                    "--confirm", ENGINE.CONFIRMATION_PHRASE, "--trash-dir", args.trash_dir,
                    "--skip-busy", "--output", str(output)]
            for open_paths, exit_code in [(None, 2), ({str(p) for p in paths}, 0)]:
                with self.subTest(exit_code=exit_code), mock.patch.object(sys, "argv", argv), \
                     mock.patch.object(ENGINE, "open_file_paths", return_value=open_paths), \
                     mock.patch.object(sys, "stderr"):
                    self.assertEqual(ENGINE.main(), exit_code)
                receipt = json.loads(output.read_text())
                self.assert_partition(receipt, args.ids)
                self.assertEqual(receipt["results"], [])
                self.assertEqual(set(receipt), {"applied_at", "results", "skipped", "not_attempted_ids", "failure",
                    "free_bytes_before", "free_bytes_after", "immediate_reclaimed_bytes", "note"})
            self.assertTrue(all(p.exists() for p in paths))

    def test_cli_preserves_move_receipt_when_capacity_is_unavailable(self):
        cases = [(32, None, None), (None, 0, None), (0, 0, 0), (32, 48, 16)]
        for before, after, reclaimed in cases:
            with self.subTest(before=before, after=after), tempfile.TemporaryDirectory() as directory:
                root = Path(directory).resolve()
                paths, _, args = self.fixtures(root, names=("one",))
                output = root / "result.json"
                argv = ["scanner", "apply", "--audit-file", args.audit_file, "--ids", *args.ids,
                        "--confirm", ENGINE.CONFIRMATION_PHRASE, "--trash-dir", args.trash_dir,
                        "--output", str(output)]
                readings = [OSError("capacity unavailable") if value is None else mock.Mock(free=value)
                            for value in (before, after)]
                with mock.patch.object(sys, "argv", argv), mock.patch.object(sys, "stderr"), \
                     mock.patch.object(ENGINE, "open_file_paths", return_value=set()), \
                     mock.patch.object(ENGINE.shutil, "disk_usage", side_effect=readings):
                    status = ENGINE.main()
                destination = Path(args.trash_dir) / paths[0].name
                self.assertTrue(destination.is_file())
                self.assertFalse(paths[0].exists())
                self.assertEqual(status, 0)
                receipt = json.loads(output.read_text())
                self.assertEqual(receipt["results"], [{"id": "one", "result": "moved-to-trash", "path": str(destination)}])
                self.assertEqual(receipt["free_bytes_before"], before)
                self.assertEqual(receipt["free_bytes_after"], after)
                self.assertEqual(receipt["immediate_reclaimed_bytes"], reclaimed)
                self.assertIsNone(receipt["failure"])


class ProcessSnapshotTests(unittest.TestCase):
    def test_snapshot_is_shared_and_reset_between_audits(self):
        def inspect(_args):
            self.assertFalse(ENGINE.any_process_matches(("fixture-owner",)))
            self.assertFalse(ENGINE.codex_is_running())
            ENGINE.protect_busy_candidates([], set())
            self.assertFalse(ENGINE.process_uses_path(Path("/fixture/cache")))
            return {}

        result = subprocess.CompletedProcess([], 0, "/usr/bin/unrelated\n", "")
        with mock.patch.object(ENGINE, "run", return_value=result) as runner, \
             mock.patch.object(ENGINE, "perform_audit", side_effect=inspect):
            ENGINE.audit(ENGINE.build_parser().parse_args(["audit"]))
            self.assertEqual(runner.call_count, 1)
            ENGINE.audit(ENGINE.build_parser().parse_args(["audit"]))
            self.assertEqual(runner.call_count, 2)
        self.assertIsNone(ENGINE._PROCESS_SNAPSHOT.get())

    def test_probe_timeouts_and_permission_errors_are_unknown(self):
        for failure in [PermissionError("fixture"), subprocess.TimeoutExpired("fixture", 1)]:
            with self.subTest(failure=failure), mock.patch.object(ENGINE, "run", side_effect=failure), \
                 mock.patch.object(Path, "is_file", return_value=True):
                self.assertIsNone(ENGINE.process_commands())
                self.assertIsNone(ENGINE.open_file_paths())
                self.assertTrue(ENGINE.process_uses_path(Path("/fixture")))


if __name__ == "__main__":
    unittest.main()
