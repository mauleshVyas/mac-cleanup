"""Exercise the resource layout used when Swift launches the bundled scanner."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_scanner import ENGINE, ENGINE_PATH


class PackagedScannerTests(unittest.TestCase):
    def test_copied_cli_rechecks_fixture_without_writing_to_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            resources = root / "Mac Cleanup.app/Contents/Resources/Scanner.bundle"
            resources.mkdir(parents=True)
            cli = Path(shutil.copy2(ENGINE_PATH, resources))
            shutil.copytree(ENGINE_PATH.parent / "cleanup_scanner", resources / "cleanup_scanner",
                            ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
            home = root / "fixture"
            home.mkdir()
            missing = home / "not-created"
            output = root / "report"
            # Isolated Python ignores PYTHONPATH and does not add the script or
            # working directory to sys.path. Leave bytecode enabled to catch writes.
            result = subprocess.run(
                [sys.executable, "-I", str(cli), "audit", "--home", str(home),
                 "--recheck-group", "access", "--recheck-path", str(missing),
                 "--output-dir", str(output), "--progress"],
                cwd=home, capture_output=True, text=True, timeout=15, check=True,
            )
            self.assertEqual(result.stdout, "MAC_CLEANUP_STAGE:measurements\n")
            self.assertEqual(result.stderr, "")
            payload = json.loads((output / "audit.json").read_text())
            self.assertIs(payload["recheck"], True)
            self.assertEqual(payload["group"], "access")
            self.assertEqual([(issue["kind"], issue["path"]) for issue in payload["scan_issues"]],
                             [("measurement", str(missing))])
            self.assertFalse(missing.exists())
            self.assertEqual(list(resources.rglob("__pycache__")), [])

    def test_report_format_is_unchanged_for_mixed_risks(self):
        gib = 1024 ** 3
        payload = {
            "created_at": "fixture",
            "candidates": [{"id": "one", "category": "Build", "risk": "regenerable", "bytes": gib,
                            "label": "Fixture", "action": "trash-path"}],
            "actionable_bytes": gib,
            "bytes_by_risk": {"preserve": gib // 2},
        }
        self.assertEqual(ENGINE.markdown_report(payload), (
            "# Mac cleanup audit\n\nCreated: fixture\n\n"
            "No cleanup has been performed. Candidate sizes are not additive on APFS.\n\n"
            "| ID | Category | Risk | Recoverable | Candidate | Action |\n"
            "|---|---|---:|---:|---|---|\n"
            "| `one` | Build | regenerable | 1.00 GiB | Fixture | trash-path |\n\n"
            "Actionable candidate size: **1.00 GiB**\n"
            "Preserve/review size: **0.50 GiB**\n\n"
            "Review each item’s evidence and regeneration cost before approving exact IDs.\n"
        ))
