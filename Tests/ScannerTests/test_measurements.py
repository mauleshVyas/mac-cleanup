import argparse
import contextlib
import json
import os
import plistlib
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE


@contextlib.contextmanager
def measurement_scope():
    token = ENGINE._AUDIT_MEASUREMENTS.set({})
    try:
        yield
    finally:
        ENGINE._AUDIT_MEASUREMENTS.reset(token)


class MeasurementTests(unittest.TestCase):
    def test_inspection_sizes_require_complete_output_and_do_not_enter_history(self):
        with tempfile.TemporaryDirectory() as directory, measurement_scope():
            home = Path(directory).resolve()
            mail = home / "Library/Mail"
            mail.mkdir(parents=True)
            for status, stderr, blocks, expected in [(0, "", 0, [0]), (0, "", 7, [7168]),
                                                      (1, "denied", 7, []), (0, "warning", 7, [])]:
                token = ENGINE._INSPECTION_SIZES.set({})
                try:
                    output = subprocess.CompletedProcess([], status, f"{blocks}\t{mail}\n", stderr)
                    with mock.patch.object(ENGINE, "run", return_value=output):
                        candidates = ENGINE.inspect_protected_personal_data(home)
                    history = ENGINE.storage_measurements(home, candidates, [], [])
                    self.assertFalse(any(item["path"] == str(mail) for item in history))
                    notes = []
                    rows = ENGINE.inspection_measurements(candidates, history, notes, [])
                    self.assertEqual([row["bytes"] for row in rows], expected)
                    self.assertEqual(bool(notes), not expected)
                    self.assertEqual(ENGINE.inspection_measurements(candidates, history, [], [str(mail)]), [])
                finally:
                    ENGINE._INSPECTION_SIZES.reset(token)

    def candidate(self, path, **kwargs):
        return ENGINE.candidate_for_path(candidate_id=path.name, category="Fixture", label=path.name,
            path=path, risk="regenerable", action="trash-path", reason="Fixture", evidence=[], regeneration_cost="Fixture",
            **kwargs)

    def artifact(self, root, name, hours):
        path = root / (name + ".xctestproducts")
        path.mkdir(parents=True)
        (path / "payload").write_bytes(b"fixture" * 100)
        marker = Path(str(path) + ENGINE.COMPLETION_SUFFIX)
        marker.write_text("done")
        stamp = time.time() - hours * 3600
        os.utime(path, (stamp, stamp))
        os.utime(marker, (stamp, stamp))
        return path

    def snapshot(self, home, keep=0, exclusions=None):
        with measurement_scope():
            workspaces = []
            candidates = ENGINE.inspect_build_mcp(home, keep_latest=keep,
                workspace_summaries=workspaces, excluded_paths=exclusions or [])
            return candidates, ENGINE.storage_measurements(home, candidates, workspaces, exclusions or [])

    def test_mcp_history_sizes_and_ids_are_invariant_to_retention(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            workspace = home / "Library/Developer/MobileBuildMCP/workspaces/demo"
            root = workspace / "test-products"
            self.artifact(root, "old", 72)
            self.artifact(root, "newer", 48)
            (workspace / "DerivedData").mkdir()
            (workspace / "logs").mkdir()
            unretained, before = self.snapshot(home)
            retained, after = self.snapshot(home, keep=2)
            self.assertNotEqual([item.id for item in unretained], [item.id for item in retained])
            self.assertEqual(before, after)
            self.assertEqual({item["path"] for item in before}, {str(root), str(workspace / "DerivedData"), str(workspace / "logs")})
            self.assertTrue(all(item["project"] == "demo" for item in before))
            self.assertTrue(all(item["id"] == "storage:" + item["path"] for item in before))

    def test_derived_data_and_small_logs_measured_without_candidate_eligibility(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            source_workspace = home / "Active.xcworkspace"
            source_workspace.mkdir()
            derived = home / "Library/Developer/Xcode/DerivedData/Active-hash"
            derived.mkdir(parents=True)
            (derived / "info.plist").write_bytes(plistlib.dumps({"WorkspacePath": str(source_workspace)}))
            log = home / "Library/Logs/app"
            log.mkdir(parents=True)
            (log / "small.log").write_text("small")
            with measurement_scope():
                candidates = ENGINE.inspect_derived_data(home) + ENGINE.inspect_user_logs(home, set())
                self.assertEqual(candidates, [])
                rows = ENGINE.storage_measurements(home, candidates, [], [])
            by_path = {item["path"]: item for item in rows}
            self.assertEqual(set(by_path), {str(derived), str(log)})
            self.assertEqual(by_path[str(derived)]["project"], "Active")
            self.assertIsNone(by_path[str(log)]["project"])

    def test_measurements_remove_ancestor_descendant_overlap(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            parent = home / "bounded-cache"
            child = parent / "child"
            child.mkdir(parents=True)
            (child / "payload").write_text("fixture")
            with measurement_scope():
                candidates = [self.candidate(child), self.candidate(parent)]
                rows = ENGINE.storage_measurements(home, candidates, [], [])
            self.assertEqual([row["path"] for row in rows], [str(parent)])

    def test_excluded_workspace_descendant_never_becomes_retention_dependent_history(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            excluded = self.artifact(root, "excluded", 72)
            self.artifact(root, "other", 48)
            candidates, rows = self.snapshot(home, exclusions=[str(excluded)])
            self.assertEqual(len(candidates), 1)
            self.assertEqual(rows, [])

    def test_unknown_workspace_size_omits_root_and_candidate_descendants(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            old = self.artifact(root, "old", 72)
            self.artifact(root, "newer", 48)
            measure = ENGINE.directory_measurement
            def root_unavailable(path):
                return None if path == root else measure(path)
            with mock.patch.object(ENGINE, "directory_measurement", side_effect=root_unavailable):
                candidates, rows = self.snapshot(home, keep=1)
            self.assertEqual([item.path for item in candidates], [str(old)])
            self.assertEqual(rows, [])

    def test_partial_failed_or_unparsable_du_is_unknown_not_zero(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve()
            values = [subprocess.CompletedProcess([], 1, stdout="100\tpath\n", stderr="Permission denied"),
                      subprocess.CompletedProcess([], 0, stdout="", stderr=""),
                      subprocess.CompletedProcess([], 0, stdout="not a size", stderr=""),
                      subprocess.CompletedProcess([], 0, stdout="-1\tpath", stderr="")]
            for value in values:
                with self.subTest(value=value), mock.patch.object(ENGINE, "run", return_value=value):
                    self.assertIsNone(ENGINE.directory_measurement(path))
            for error in [PermissionError("blocked"), subprocess.TimeoutExpired("du", 180)]:
                with self.subTest(error=error), mock.patch.object(ENGINE, "run", side_effect=error):
                    self.assertIsNone(ENGINE.directory_measurement(path))
            with mock.patch.object(ENGINE, "run", return_value=subprocess.CompletedProcess([], 0, stdout="0\tpath", stderr="")):
                self.assertEqual(ENGINE.directory_measurement(path), 0)
            self.assertIsNone(ENGINE.directory_measurement(path / "missing"))

    def test_unknown_generic_candidate_measurement_is_not_recorded_as_zero(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            path = home / "cache"
            path.mkdir()
            failed = subprocess.CompletedProcess([], 1, stdout="10\tcache", stderr="Permission denied")
            with measurement_scope(), mock.patch.object(ENGINE, "run", return_value=failed):
                candidate = self.candidate(path)
                self.assertEqual(candidate.bytes, 0)
                self.assertEqual((candidate.risk, candidate.action), ("preserve", "report-only"))
                self.assertIsNone(candidate.fingerprint)
                self.assertEqual(candidate.reason, ENGINE.PolicyMessages.MEASUREMENT_UNAVAILABLE)
                self.assertEqual(ENGINE.storage_measurements(home, [candidate], [], []), [])

    def test_zero_sized_directory_needs_a_successful_fresh_measurement(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve()
            empty = subprocess.CompletedProcess([], 0, stdout="0\tcache", stderr="")
            with mock.patch.object(ENGINE, "run", return_value=empty):
                candidate = self.candidate(path)
                self.assertEqual(candidate.action, "trash-path")
                self.assertEqual(candidate.fingerprint["bytes"], 0)
                ENGINE.validate_apply_identity(candidate.as_dict())
            partial = subprocess.CompletedProcess([], 1, stdout="0\tcache", stderr="Permission denied")
            with mock.patch.object(ENGINE, "run", return_value=partial):
                with self.assertRaisesRegex(RuntimeError, "complete size could not be measured"):
                    ENGINE.validate_apply_identity(candidate.as_dict())

    def test_regular_file_candidate_reports_disk_usage_but_validates_file_length(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve() / "example.log"
            path.write_bytes(b"hello")
            candidate = self.candidate(path)
            self.assertEqual(candidate.bytes, ENGINE.directory_measurement(path))
            self.assertNotEqual(candidate.bytes, path.stat().st_size)
            self.assertEqual(candidate.fingerprint["bytes"], path.stat().st_size)
            ENGINE.validate_apply_identity(candidate.as_dict())
            explicit = self.candidate(path, measured_size=path.stat().st_size)
            self.assertEqual(explicit.bytes, path.stat().st_size)
            ENGINE.validate_apply_identity(explicit.as_dict())

    def test_unmeasured_simulator_device_is_never_proposed_for_deletion(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            data = home / "device-data"
            data.mkdir()
            inventory = {"devices": {"fixture-runtime": [
                {"udid": "fixture-device", "state": "Shutdown", "isAvailable": False, "dataPath": str(data)}
            ]}}
            with mock.patch.object(ENGINE, "simctl_json", side_effect=[inventory, {}]), mock.patch.object(
                ENGINE, "run", side_effect=subprocess.TimeoutExpired("du", 180)
            ):
                item, = ENGINE.inspect_simulators(home)
            self.assertEqual((item.risk, item.action), ("preserve", "report-only"))
            self.assertIsNone(item.fingerprint)
            with mock.patch.object(ENGINE, "simctl_json", side_effect=[{}, inventory]), mock.patch.object(
                ENGINE, "run", return_value=subprocess.CompletedProcess([], 0, stdout="2\tdevice-data", stderr="")
            ):
                verified, = ENGINE.inspect_simulators(home)
            self.assertEqual((verified.identifier, verified.device_set), ("fixture-device", "previews"))
            self.assertEqual((verified.action, verified.bytes), ("simctl-delete-device", 2048))
            self.assertEqual(verified.fingerprint["bytes"], verified.bytes)

    def test_new_measurement_traversal_is_bounded_and_warns_without_changing_candidates(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            for name in ["first", "second"]:
                log = home / "Library/Logs" / name
                log.mkdir(parents=True)
                (log / "payload").write_text("fixture")
            warnings = []
            with measurement_scope(), mock.patch.object(ENGINE, "MAX_INVARIANT_MEASUREMENT_ENTRIES", 1):
                rows = ENGINE.storage_measurements(home, [], [], [], warnings)
            self.assertEqual(len(rows), 1)
            self.assertEqual(len(warnings), 1)
            self.assertIn("first 1 entries", warnings[0])
            self.assertIn(str(home / "Library/Logs"), warnings[0])

    def test_measurement_cache_exists_only_inside_a_read_only_audit(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve()
            result = subprocess.CompletedProcess([], 0, stdout="1\tpath", stderr="")
            with mock.patch.object(ENGINE, "run", return_value=result) as runner:
                with measurement_scope():
                    self.assertEqual(ENGINE.directory_measurement(path), 1024)
                    self.assertEqual(ENGINE.directory_measurement(path), 1024)
                    self.assertEqual(runner.call_count, 1)
                self.assertEqual(ENGINE.directory_measurement(path), 1024)
                self.assertEqual(runner.call_count, 2)
            with mock.patch.object(ENGINE, "perform_audit", side_effect=RuntimeError("fixture")):
                with self.assertRaisesRegex(RuntimeError, "fixture"):
                    ENGINE.audit(argparse.Namespace())
            self.assertIsNone(ENGINE._AUDIT_MEASUREMENTS.get())

    def test_read_only_audit_exports_workspace_and_measurement_arrays(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            self.artifact(root, "old", 48)
            args = argparse.Namespace(home=str(home), applications=str(home / "Applications"), scan_root=[],
                test_products_project_policies=json.dumps({"mobilebuildmcp:demo": {
                    "keep_latest": 1, "minimum_age_hours": 24, "maximum_bytes": None,
                }}))
            suppressed = ["installed_xcodes", "runtime_inventory", "inspect_known_caches", "inspect_user_logs",
                "inspect_old_installers", "inspect_large_files", "inspect_installed_apps", "inspect_large_support_data",
                "inspect_protected_personal_data", "inspect_user_trash", "inspect_derived_data", "inspect_documentation",
                "inspect_simulators", "inspect_runtimes", "inspect_orphan_runtime_volumes", "inspect_dyld_caches",
                "inspect_managed_components", "inspect_xcodes", "inspect_archives", "inspect_device_support", "inspect_logs",
                "inspect_xctest_devices", "inspect_legacy_docsets", "inspect_cocoapods", "inspect_codex_storage", "inspect_project_builds"]
            with contextlib.ExitStack() as stack:
                for name in suppressed:
                    stack.enter_context(mock.patch.object(ENGINE, name, return_value=[]))
                stack.enter_context(mock.patch.object(ENGINE, "open_file_paths", return_value=set()))
                payload = ENGINE.audit(args)
            self.assertEqual(payload["candidates"], [])
            self.assertEqual(payload["measurement_warnings"], [])
            self.assertEqual(payload["test_product_workspaces"][0]["id"], "mobilebuildmcp:demo")
            self.assertEqual(payload["storage_measurements"][0]["path"], str(root))
            self.assertGreater(payload["storage_measurements"][0]["bytes"], 0)
            self.assertTrue(root.exists())


if __name__ == "__main__":
    unittest.main()
