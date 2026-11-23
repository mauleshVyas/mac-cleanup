import argparse
import importlib.util
import json
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock


ENGINE_PATH = (
    Path(__file__).resolve().parents[2]
    / "Sources/XcodeCleanupCore/Resources/xcode_disk_cleanup.py"
)
SPEC = importlib.util.spec_from_file_location("xcode_disk_cleanup", ENGINE_PATH)
assert SPEC is not None and SPEC.loader is not None
ENGINE = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = ENGINE
previous_bytecode_setting = sys.dont_write_bytecode
sys.dont_write_bytecode = True
try:
    SPEC.loader.exec_module(ENGINE)
finally:
    sys.dont_write_bytecode = previous_bytecode_setting


class ScannerTests(unittest.TestCase):
    def create_completed_artifact(self, root: Path, name: str) -> Path:
        artifact = root / name
        artifact.mkdir(parents=True)
        (artifact / "payload").write_bytes(b"generated")
        marker = Path(str(artifact) + ENGINE.COMPLETION_SUFFIX)
        marker.write_text("completed\n")
        old = time.time() - (2 * 60 * 60)
        os.utime(artifact, (old, old))
        os.utime(marker, (old, old))
        return artifact

    def test_groups_fully_completed_test_products(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            root = (
                home
                / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            )
            self.create_completed_artifact(root, "one.xctestproducts")
            self.create_completed_artifact(root, "two.xctestproducts")

            candidates = ENGINE.inspect_build_mcp(home)
            test_products = [
                candidate
                for candidate in candidates
                if candidate.id == "mobilebuildmcp:test-products:demo"
            ]

            self.assertEqual(len(test_products), 1)
            self.assertEqual(test_products[0].path, str(root.resolve()))
            self.assertEqual(test_products[0].risk, "regenerable")
            self.assertEqual(test_products[0].action, "trash-path")

    def test_keeps_incomplete_test_products_out_of_grouped_candidate(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            root = (
                home
                / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            )
            completed = self.create_completed_artifact(root, "done.xctestproducts")
            incomplete = root / "active.xctestproducts"
            incomplete.mkdir()
            (incomplete / "payload").write_bytes(b"active")

            candidates = ENGINE.inspect_build_mcp(home)
            ids = {candidate.id for candidate in candidates}

            self.assertIn(
                "mobilebuildmcp:test-products:demo:done.xctestproducts",
                ids,
            )
            self.assertNotIn("mobilebuildmcp:test-products:demo", ids)
            self.assertFalse(any(candidate.path == str(incomplete.resolve()) for candidate in candidates))
            self.assertTrue(any(candidate.path == str(completed.resolve()) for candidate in candidates))

    def test_codex_cache_is_actionable_and_user_data_is_preserved(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            (home / "Library/Caches/Codex").mkdir(parents=True)
            (home / "Library/Caches/Codex/cache").write_bytes(b"cache")
            (home / ".codex/cache").mkdir(parents=True)
            (home / ".codex/sessions").mkdir(parents=True)
            (home / ".codex/auth.json").write_text("{}")

            by_id = {
                candidate.id: candidate
                for candidate in ENGINE.inspect_codex_storage(home, codex_running=False)
            }

            self.assertEqual(by_id["codex:cache:browser"].action, "trash-path")
            self.assertEqual(by_id["codex:cache:agent"].risk, "regenerable")
            self.assertEqual(by_id["codex:preserve:sessions"].action, "report-only")
            self.assertEqual(by_id["codex:preserve:credentials"].risk, "preserve")

    def test_codex_cache_is_locked_while_codex_runs(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            (home / "Library/Caches/Codex").mkdir(parents=True)

            by_id = {
                candidate.id: candidate
                for candidate in ENGINE.inspect_codex_storage(home, codex_running=True)
            }

            self.assertEqual(by_id["codex:cache:browser"].risk, "preserve")
            self.assertEqual(by_id["codex:cache:browser"].action, "report-only")

    def test_process_probe_failure_is_fail_closed(self):
        with mock.patch.object(ENGINE, "run", side_effect=PermissionError("blocked")):
            self.assertTrue(ENGINE.codex_is_running())
            self.assertTrue(ENGINE.process_uses_path(Path("/tmp/generated")))
            self.assertTrue(ENGINE.any_process_matches(("browser",)))

    def test_known_cache_is_recommended_only_when_owner_is_inactive(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            cache = home / "Library/Caches/Google/Chrome"
            cache.mkdir(parents=True)
            (cache / "cached-response").write_bytes(b"cache")

            with mock.patch.object(ENGINE, "any_process_matches", return_value=False):
                inactive = {
                    candidate.id: candidate
                    for candidate in ENGINE.inspect_known_caches(home)
                }
            with mock.patch.object(ENGINE, "any_process_matches", return_value=True):
                active = {
                    candidate.id: candidate
                    for candidate in ENGINE.inspect_known_caches(home)
                }

            self.assertEqual(inactive["cache:chrome"].risk, "regenerable")
            self.assertEqual(inactive["cache:chrome"].action, "trash-path")
            self.assertEqual(active["cache:chrome"].risk, "preserve")
            self.assertEqual(active["cache:chrome"].action, "report-only")

    def test_large_personal_files_are_report_only(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            movie = home / "Movies/export.mov"
            movie.parent.mkdir(parents=True)
            movie.write_bytes(b"video")

            with mock.patch.object(ENGINE, "spotlight_files", return_value={movie}), mock.patch.object(
                ENGINE, "MIN_LARGE_FILE_BYTES", 1
            ):
                candidates = ENGINE.inspect_large_files(home)

            self.assertEqual(len(candidates), 1)
            self.assertEqual(candidates[0].risk, "preserve")
            self.assertEqual(candidates[0].action, "report-only")

    def test_open_handle_matching_is_descendant_aware(self):
        root = Path("/tmp/generated")
        self.assertTrue(
            ENGINE.path_has_open_handle(root, {"/tmp/generated/logs/build.log"})
        )
        self.assertFalse(
            ENGINE.path_has_open_handle(root, {"/tmp/generated-sibling/build.log"})
        )

    def test_preflights_every_path_before_first_move(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            first = root / "first"
            second = root / "second"
            first.mkdir()
            second.mkdir()
            first_fingerprint = ENGINE.fingerprint(first)
            second_fingerprint = ENGINE.fingerprint(second)
            assert first_fingerprint is not None and second_fingerprint is not None
            second_fingerprint["inode"] += 1

            audit = root / "audit.json"
            audit.write_text(
                json.dumps(
                    {
                        "candidates": [
                            {
                                "id": "first",
                                "path": str(first),
                                "action": "trash-path",
                                "fingerprint": first_fingerprint,
                            },
                            {
                                "id": "second",
                                "path": str(second),
                                "action": "trash-path",
                                "fingerprint": second_fingerprint,
                            },
                        ]
                    }
                )
            )
            arguments = argparse.Namespace(
                confirm=ENGINE.CONFIRMATION_PHRASE,
                audit_file=str(audit),
                ids=["first", "second"],
                confirm_irreversible=None,
                trash_dir=str(root / "Trash"),
            )

            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()), mock.patch.object(
                ENGINE, "process_uses_path", return_value=False
            ):
                with self.assertRaisesRegex(RuntimeError, "identity or contents changed"):
                    ENGINE.apply_cleanup(arguments)

            self.assertTrue(first.exists())
            self.assertTrue(second.exists())

    def test_trash_destinations_are_unique_for_same_named_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            first = root / "one/logs"
            second = root / "two/logs"
            first.mkdir(parents=True)
            second.mkdir(parents=True)
            trash_root = root / "Trash"

            first_destination = ENGINE.trash(first, trash_root)
            second_destination = ENGINE.trash(second, trash_root)

            self.assertNotEqual(first_destination, second_destination)
            self.assertTrue(first_destination.exists())
            self.assertTrue(second_destination.exists())

    def test_late_failure_preserves_completed_move_and_stops_remaining_items(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            paths = [root / name for name in ("one", "two", "three")]
            for path in paths:
                path.write_text("fixture")
            audit = root / "audit.json"
            audit.write_text(json.dumps({"candidates": [
                {"id": p.name, "path": str(p), "action": "trash-path", "fingerprint": ENGINE.fingerprint(p)}
                for p in paths
            ]}))
            output = root / "result.json"
            argv = ["scanner", "apply", "--audit-file", str(audit), "--ids", *[p.name for p in paths],
                    "--confirm", ENGINE.CONFIRMATION_PHRASE, "--trash-dir", str(root / "Trash"),
                    "--output", str(output)]
            move = ENGINE.trash

            def change_next_target(path, trash_root):
                result = move(path, trash_root)
                paths[1].write_text("changed during operation")
                return result

            with mock.patch.object(sys, "argv", argv), mock.patch.object(
                ENGINE, "open_file_paths", return_value=set()
            ), mock.patch.object(ENGINE, "process_commands", return_value=()), mock.patch.object(
                ENGINE, "trash", side_effect=change_next_target
            ), mock.patch.object(sys, "stderr"):
                self.assertEqual(ENGINE.main(), 2)

            receipt = json.loads(output.read_text())
            self.assertEqual([result["id"] for result in receipt["results"]], ["one"])
            self.assertIn("identity or contents changed", receipt["failure"])
            self.assertTrue((root / "Trash/one").exists())
            self.assertTrue(all(path.exists() for path in paths[1:]))

    def test_running_cache_owner_blocks_even_without_open_handle(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            item = {"id": "cache:chrome", "action": "trash-path", "path": str(root),
                    "fingerprint": ENGINE.fingerprint(root)}
            owners = {spec[0]: spec[4] for spec in ENGINE.known_cache_specs(root)}
            with mock.patch.object(ENGINE, "any_process_matches", return_value=True), mock.patch.object(
                ENGINE, "process_commands", return_value=()
            ):
                with self.assertRaisesRegex(RuntimeError, "now running"):
                    ENGINE.validate_apply_item(item, set(), owners, root)

    def test_rechecks_device_availability_and_runtime_status(self):
        device = {"id": "device", "identifier": "fixture", "action": "simctl-delete-device"}
        devices = {"devices": {"runtime": [{"udid": "fixture", "state": "Booted", "isAvailable": True}]}}
        with mock.patch.object(ENGINE, "simctl_json", return_value=devices):
            with self.assertRaisesRegex(RuntimeError, "no longer confirmed unavailable"):
                ENGINE.validate_apply_item(device, set(), {}, Path("/unused"))
        runtime = {"id": "runtime", "identifier": "fixture", "action": "simctl-runtime-delete"}
        with mock.patch.object(ENGINE, "runtime_inventory", return_value=[]), mock.patch.object(
            ENGINE, "installed_xcodes", return_value=[]
        ):
            with self.assertRaisesRegex(RuntimeError, "no longer confirmed stale"):
                ENGINE.validate_apply_item(runtime, set(), {}, Path("/unused"))

    def test_simulator_commands_are_exact_and_need_separate_confirmation(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            items = [
                {"id": "device", "identifier": "device-fixture", "device_set": "previews",
                 "action": "simctl-delete-device"},
                {"id": "runtime", "identifier": "runtime-fixture", "action": "simctl-runtime-delete"},
            ]
            audit = root / "audit.json"
            audit.write_text(json.dumps({"candidates": items}))
            args = argparse.Namespace(confirm=ENGINE.CONFIRMATION_PHRASE, audit_file=str(audit),
                                      ids=["device", "runtime"], confirm_irreversible=None,
                                      trash_dir=str(root / "Trash"))
            live_device = {"devices": {"fixture": [{"udid": "device-fixture", "state": "Shutdown",
                                                     "isAvailable": False}]}}
            live_runtime = mock.Mock(identifier="runtime-fixture", action="simctl-runtime-delete")
            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()), mock.patch.object(
                ENGINE, "simctl_json", return_value=live_device
            ), mock.patch.object(ENGINE, "runtime_inventory", return_value=[]), mock.patch.object(
                ENGINE, "installed_xcodes", return_value=[]
            ), mock.patch.object(ENGINE, "inspect_runtimes", return_value=[live_runtime]), mock.patch.object(
                ENGINE, "run", return_value=mock.Mock(returncode=0)
            ) as runner:
                with self.assertRaisesRegex(RuntimeError, "separate irreversible confirmation"):
                    ENGINE.apply_cleanup(args)
                runner.assert_not_called()
                args.confirm_irreversible = ENGINE.IRREVERSIBLE_PHRASE
                receipt = ENGINE.apply_cleanup(args)

            self.assertIsNone(receipt["failure"])
            self.assertEqual([result["id"] for result in receipt["results"]], ["device", "runtime"])
            self.assertEqual(runner.call_args_list, [
                mock.call(["/usr/bin/xcrun", "simctl", "--set", "previews", "delete", "device-fixture"], timeout=60),
                mock.call(["/usr/bin/xcrun", "simctl", "runtime", "delete", "runtime-fixture"], timeout=300),
            ])

    def test_refuses_redirected_trash(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            source = root / "fixture"
            source.touch()
            elsewhere = root / "elsewhere"
            elsewhere.mkdir()
            trash = root / "Trash"
            trash.symlink_to(elsewhere)
            with self.assertRaisesRegex(RuntimeError, "redirected Trash"):
                ENGINE.trash(source, trash)
            self.assertTrue(source.exists())
            self.assertEqual(list(elsewhere.iterdir()), [])

    def test_preserves_custom_docset_and_can_validate_regular_log(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            docset = root / "Library/Developer/Shared/Documentation/DocSets/Custom.docset"
            docset.mkdir(parents=True)
            log = root / "Library/Logs/Example.log"
            log.parent.mkdir(parents=True)
            log.write_text("five!")
            with mock.patch.object(ENGINE, "MIN_VISIBLE_LOG_BYTES", 1):
                result = ENGINE.inspect_user_logs(root, set())[0]
            self.assertEqual(result.fingerprint["bytes"], log.stat().st_size)
            ENGINE.validate_fingerprint(log, result.fingerprint)
            self.assertEqual(ENGINE.inspect_legacy_docsets(root)[0].action, "report-only")

    def test_device_support_uses_os_version_within_each_model_and_protects_unknowns(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            support = root / "Library/Developer/Xcode/iOS DeviceSupport"
            expected = {
                "iPhone18,3 27.0 (A)": "report-only",
                "iPhone16,2 27.0.1 (B)": "trash-path",
                "iPhone16,2 27.2 (C)": "report-only",
                "iPhone16,2 27.2 (D)": "report-only",
                "Local Symbols": "report-only",
            }
            for name in expected:
                (support / name).mkdir(parents=True)
            actual = {Path(candidate.path).name: candidate.action
                      for candidate in ENGINE.inspect_device_support(root, model_names={})}
            self.assertEqual(actual, expected)

    def test_fingerprint_rejects_content_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "candidate"
            root.mkdir()
            expected = ENGINE.fingerprint(root)
            assert expected is not None
            (root / "new-build-product").write_bytes(b"changed")

            with self.assertRaisesRegex(RuntimeError, "identity or contents changed"):
                ENGINE.validate_fingerprint(root, expected)

    def test_file_fingerprint_uses_logical_file_size_consistently(self):
        with tempfile.TemporaryDirectory() as directory:
            installer = Path(directory) / "Example.dmg"
            installer.write_bytes(b"installer-bytes")
            expected = ENGINE.fingerprint(installer, installer.stat().st_size)

            ENGINE.validate_fingerprint(installer, expected)


if __name__ == "__main__":
    unittest.main()
