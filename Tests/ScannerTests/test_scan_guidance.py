import argparse
import contextlib
import io
import json
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE


@contextlib.contextmanager
def issues_scope():
    token = ENGINE._AUDIT_ISSUES.set([])
    try:
        yield ENGINE._AUDIT_ISSUES.get()
    finally:
        ENGINE._AUDIT_ISSUES.reset(token)


class ScanGuidanceTests(unittest.TestCase):
    def setUp(self):
        for name, value in (("process_commands", ()), ("open_file_paths", set())):
            patcher = mock.patch.object(ENGINE, name, return_value=value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def args(self, home, group):
        return ENGINE.build_parser().parse_args(["audit", "--home", str(home), "--recheck-group", group,
                                                "--test-products-keep-latest", "1", "--test-products-min-age-hours", "24"])

    def artifact(self, root, name, age, completed=True):
        artifact = root / (name + ".xctestproducts")
        artifact.mkdir(parents=True)
        (artifact / "data").write_text("fixture")
        stamp = time.time() - age * 3600
        os.utime(artifact, (stamp, stamp))
        if completed:
            marker = Path(str(artifact) + ENGINE.COMPLETION_SUFFIX)
            marker.write_text("done")
            os.utime(marker, (stamp, stamp))
        return artifact

    def test_stage_protocol_is_opt_in(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            ENGINE.emit_stage(argparse.Namespace(), "bundles")
            self.assertEqual(output.getvalue(), "")
            ENGINE.emit_stage(argparse.Namespace(progress=True), "bundles")
        self.assertEqual(output.getvalue(), "MAC_CLEANUP_STAGE:bundles\n")

    def test_bundle_recheck_reports_protection_without_candidates(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            self.artifact(root, "newest", 1)
            self.artifact(root, "recent", 2)
            self.artifact(root, "unfinished", 100, completed=False)
            self.artifact(root, "old", 72)
            before = sorted(str(p) for p in root.rglob("*"))
            result = ENGINE.audit(self.args(home, "bundles"))
            self.assertTrue(result["recheck"])
            self.assertNotIn("candidates", result)
            self.assertEqual({i["kind"] for i in result["scan_issues"]}, {"retained", "recent", "incomplete"})
            self.assertTrue(all(i["workspace_id"] == "mobilebuildmcp:demo" for i in result["scan_issues"]))
            self.assertEqual(before, sorted(str(p) for p in root.rglob("*")))

    def test_active_cache_recheck_clears_after_owner_exits(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            path = home / "Library/Caches/com.spotify.client"
            path.mkdir(parents=True)
            (path / "fixture").write_bytes(b"x" * 4096)
            with mock.patch.object(ENGINE, "any_process_matches", return_value=True):
                blocked = ENGINE.audit(self.args(home, "caches"))
            self.assertTrue(any(i["candidate_id"] == "cache:spotify" for i in blocked["scan_issues"]))
            with mock.patch.object(ENGINE, "any_process_matches", return_value=False):
                clear = ENGINE.audit(self.args(home, "caches"))
            self.assertEqual(clear["scan_issues"], [])
            self.assertTrue(path.exists())

    def test_activity_recheck_does_not_run_full_discovery(self):
        with mock.patch.object(ENGINE, "developer_tools_busy", return_value=True), \
             mock.patch.object(ENGINE, "installed_xcodes", side_effect=AssertionError("full scan")), \
             mock.patch.object(ENGINE, "inspect_build_mcp", side_effect=AssertionError("unrelated group")):
            value = ENGINE.audit(self.args(Path("/private/tmp"), "activity"))
        self.assertEqual(value["scan_issues"][0]["group"], "activity")

    def test_measurement_failure_is_explicit_and_deduplicated(self):
        with tempfile.TemporaryDirectory() as directory, issues_scope() as issues:
            path = Path(directory).resolve()
            with mock.patch.object(ENGINE, "run", return_value=subprocess.CompletedProcess([], 1, "32 partial", "denied")):
                self.assertIsNone(ENGINE.directory_measurement(path))
                self.assertIsNone(ENGINE.directory_measurement(path))
            self.assertEqual(len(issues), 1)
            self.assertEqual(issues[0]["kind"], "measurement")
            self.assertIn("timeout", issues[0]["detail"])

    def test_scoped_access_rejects_home_root_and_external_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            for path in [str(home), "/", "/Applications"]:
                args = self.args(home, "access")
                args.recheck_path = path
                with self.assertRaisesRegex(RuntimeError, "scoped read-only"):
                    ENGINE.audit(args)

    def test_missing_access_path_is_not_falsely_cleared(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            args = self.args(home, "access")
            args.recheck_path = str(home / "missing")
            value = ENGINE.audit(args)
            self.assertEqual(value["scan_issues"][0]["kind"], "measurement")

    def test_scoped_access_rejects_symlink_ancestor(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            target = home / "real"
            target.mkdir()
            (target / "cache").mkdir()
            (home / "redirected").symlink_to(target, target_is_directory=True)
            args = self.args(home, "access")
            args.recheck_path = str(home / "redirected/cache")
            with self.assertRaisesRegex(RuntimeError, "scoped read-only"):
                ENGINE.audit(args)

    def test_logs_recheck_emits_recognized_progress(self):
        with tempfile.TemporaryDirectory() as directory:
            args = self.args(Path(directory).resolve(), "logs")
            args.progress = True
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                ENGINE.audit(args)
            self.assertIn("MAC_CLEANUP_STAGE:caches", output.getvalue())
            self.assertNotIn("MAC_CLEANUP_STAGE:logs", output.getvalue())

    def test_recheck_payload_is_rejected_before_cleanup_preflight(self):
        with tempfile.TemporaryDirectory() as directory:
            audit = Path(directory) / "fixture.json"
            audit.write_text(json.dumps({"recheck": True, "candidates": [{"id": "crafted"}]}))
            args = argparse.Namespace(confirm=ENGINE.CONFIRMATION_PHRASE, audit_file=str(audit), ids=["crafted"])
            with mock.patch.object(ENGINE, "open_file_paths", side_effect=AssertionError("must not preflight")):
                with self.assertRaisesRegex(RuntimeError, "cannot authorize cleanup"):
                    ENGINE.apply_cleanup(args)

    def test_issue_collection_is_bounded_and_scope_is_restored(self):
        with issues_scope() as issues:
            for i in range(1100):
                ENGINE.add_issue("measurement", "access", str(i), f"/fixture/{i}", "fixture")
            self.assertEqual(len(issues), 1000)
        self.assertIsNone(ENGINE._AUDIT_ISSUES.get())
