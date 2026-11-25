import argparse
import json
import os
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE


class BudgetTests(unittest.TestCase):
    def artifact(self, root, name, hours, completed=True):
        path = root / (name + ".xctestproducts")
        path.mkdir(parents=True)
        (path / "payload").write_bytes(b"fixture" * 100)
        stamp = time.time() - hours * 3600
        os.utime(path, (stamp, stamp))
        if completed:
            marker = Path(str(path) + ENGINE.COMPLETION_SUFFIX)
            marker.write_text("done")
            os.utime(marker, (stamp, stamp))
        return path

    def policy(self, maximum=150, keep=0, age=24):
        return {"keep_latest": keep, "minimum_age_hours": age, "maximum_bytes": maximum}

    def inspect(self, home, policy, **kwargs):
        return [item for item in ENGINE.inspect_build_mcp(
            home, project_policies={"mobilebuildmcp:demo": policy}, **kwargs
        ) if ":test-products:" in item.id]

    def test_named_keeping_reasons_never_become_candidates(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            ages = {"newest": 1, "recent": 2, "middle": 50, "oldest": 100, "excluded": 60}
            paths = {name: self.artifact(root, name, age) for name, age in ages.items()}
            self.artifact(root, "unfinished", 200, completed=False)
            keeping = {}
            sizes = {root: 600, **{path: 100 for path in paths.values()}}
            with mock.patch.object(ENGINE, "directory_measurement", side_effect=sizes.get):
                found = self.inspect(home, self.policy(maximum=500, keep=1), kept_by_workspace=keeping,
                                     excluded_paths=[str(paths["excluded"])])
            self.assertEqual([item.path for item in found], [str(paths["oldest"])])
            self.assertEqual(keeping["mobilebuildmcp:demo"], {
                name + ".xctestproducts": reason for name, reason in [
                    ("newest", "retained"), ("recent", "recent"), ("unfinished", "incomplete"),
                    ("middle", "withinBudget"), ("excluded", "excluded")]})
            with mock.patch.object(ENGINE, "directory_measurement", return_value=None):
                self.assertEqual(self.inspect(home, self.policy(), kept_by_workspace=keeping), [])
            self.assertEqual(keeping["mobilebuildmcp:demo"]["oldest.xctestproducts"], "unverified")

    def test_budget_selects_oldest_only_and_never_groups_root(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            paths = [self.artifact(root, name, age) for name, age in [("new", 48), ("mid", 72), ("old", 96)]]
            sizes = {root: 300, **{path: 100 for path in paths}}
            with mock.patch.object(ENGINE, "directory_measurement", side_effect=lambda path: sizes.get(path)):
                found = self.inspect(home, self.policy(maximum=200))
            self.assertEqual([item.path for item in found], [str(paths[2])])
            self.assertEqual(found[0].bytes, 100)
            self.assertNotEqual(found[0].id, "mobilebuildmcp:test-products:demo")

    def test_under_budget_returns_no_candidates_but_workspace_metadata(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            self.artifact(root, "old", 48)
            summaries = []
            with mock.patch.object(ENGINE, "directory_measurement", return_value=100):
                self.assertEqual(self.inspect(home, self.policy(maximum=100), workspace_summaries=summaries), [])
            self.assertEqual(summaries, [{
                "id": "mobilebuildmcp:demo", "provider": "MobileBuildMCP", "name": "demo", "path": str(root),
                "bytes": 100, **self.policy(maximum=100), "eligible_bytes": 0, "remaining_bytes": 100,
            }])

    def test_budget_counts_unknown_and_incomplete_but_protects_them_and_latest_and_recent(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            newest = self.artifact(root, "newest", 2)
            recent = self.artifact(root, "recent", 20)
            old = self.artifact(root, "old", 48)
            older = self.artifact(root, "older", 72)
            incomplete = self.artifact(root, "incomplete", 100, completed=False)
            (root / "unknown-note").write_text("keep")
            summaries = []
            sizes = {root: 600, old: 100, older: 100, newest: 100, recent: 100, incomplete: 100}
            with mock.patch.object(ENGINE, "directory_measurement", side_effect=lambda path: sizes.get(path)):
                found = self.inspect(home, self.policy(maximum=100, keep=1), workspace_summaries=summaries)
            self.assertEqual([item.path for item in found], [str(older), str(old)])
            self.assertEqual(summaries[0]["remaining_bytes"], 400)
            self.assertTrue(all(path.exists() for path in [newest, recent, incomplete, root / "unknown-note"]))

    def test_exclusions_are_removed_before_budget_selection(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            excluded = self.artifact(root, "oldest", 96)
            middle = self.artifact(root, "middle", 72)
            newest = self.artifact(root, "newest", 48)
            summaries = []
            sizes = {root: 300, excluded: 100, middle: 100, newest: 100}
            with mock.patch.object(ENGINE, "directory_measurement", side_effect=lambda path: sizes.get(path)):
                found = self.inspect(home, self.policy(), excluded_paths=[str(excluded)], workspace_summaries=summaries)
                whole_excluded = self.inspect(home, self.policy(), excluded_paths=[str(root)])
            self.assertEqual([item.path for item in found], [str(middle), str(newest)])
            self.assertEqual(summaries[0]["eligible_bytes"], 200)
            self.assertEqual(summaries[0]["remaining_bytes"], 100)
            self.assertEqual(whole_excluded, [])

    def test_exclusions_prevent_no_budget_group_but_keep_other_artifact(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            excluded = self.artifact(root, "excluded", 72)
            other = self.artifact(root, "other", 48)
            found = self.inspect(home, self.policy(maximum=None), excluded_paths=[str(excluded)])
            self.assertEqual([item.path for item in found], [str(other)])

    def test_unknown_root_or_artifact_measurement_fails_budget_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            old = self.artifact(root, "old", 48)
            for sizes in [{root: None, old: 100}, {root: 100, old: None}]:
                summaries = []
                with self.subTest(sizes=sizes), mock.patch.object(
                    ENGINE, "directory_measurement", side_effect=lambda path: sizes.get(path)
                ):
                    self.assertEqual(self.inspect(home, self.policy(maximum=50), workspace_summaries=summaries), [])
                self.assertEqual(summaries[0]["bytes"], sizes[root])
                self.assertEqual(summaries[0]["eligible_bytes"], 0)
                self.assertEqual(summaries[0]["remaining_bytes"], sizes[root])

    def test_policy_override_isolated_by_provider_and_workspace_with_colon(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            for provider, name in [("MobileBuildMCP", "demo:branch"), ("MobileBuildMCP", "other"), ("XcodeBuildMCP", "demo:branch")]:
                self.artifact(home / "Library/Developer" / provider / "workspaces" / name / "test-products", "old", 48)
            summaries = []
            found = ENGINE.inspect_build_mcp(home, keep_latest=1,
                project_policies={"mobilebuildmcp:demo:branch": self.policy(maximum=None)}, workspace_summaries=summaries)
            self.assertEqual([item.id for item in found], ["mobilebuildmcp:test-products:demo:branch"])
            by_id = {item["id"]: item for item in summaries}
            self.assertEqual(by_id["mobilebuildmcp:demo:branch"]["keep_latest"], 0)
            self.assertEqual(by_id["mobilebuildmcp:other"]["keep_latest"], 1)
            self.assertEqual(by_id["xcodebuildmcp:demo:branch"]["keep_latest"], 1)

    def test_workspace_without_test_products_is_discoverable_unknown_not_zero(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            workspace = home / "Library/Developer/MobileBuildMCP/workspaces/empty"
            workspace.mkdir(parents=True)
            summaries = []
            self.assertEqual(ENGINE.inspect_build_mcp(home, workspace_summaries=summaries), [])
            self.assertEqual(len(summaries), 1)
            self.assertIsNone(summaries[0]["bytes"])
            self.assertIsNone(summaries[0]["remaining_bytes"])
            self.assertEqual(summaries[0]["eligible_bytes"], 0)

    def test_strict_project_policy_validation(self):
        invalid = [None, [], "bad JSON", {"unknown:demo": self.policy()}, {"mobilebuildmcp:": self.policy()},
                   {"mobilebuildmcp:../demo": self.policy()}, {"mobilebuildmcp:..": self.policy()},
                   {"mobilebuildmcp:demo\n": self.policy()}, {"mobilebuildmcp:demo": {}},
                   {"mobilebuildmcp:demo": {**self.policy(), "unexpected": 1}}]
        for field, values in [("keep_latest", [-1, 101, True, 1.5, "1", None]),
                              ("minimum_age_hours", [0, 8761, True, 24.5, "24"]),
                              ("maximum_bytes", [0, -1, 1024 ** 5 + 1, True, 1.5, "100"])]:
            invalid.extend({"mobilebuildmcp:demo": {**self.policy(), field: value}} for value in values)
        for value in invalid:
            with self.subTest(value=value), self.assertRaisesRegex(RuntimeError, "Project test-bundle policies"):
                ENGINE.cleanup_policy(argparse.Namespace(test_products_project_policies=json.dumps(value)))
        for raw in ["{", '{"mobilebuildmcp:demo":{},"mobilebuildmcp:demo":{}}']:
            with self.subTest(raw=raw), self.assertRaisesRegex(RuntimeError, "Project test-bundle policies"):
                ENGINE.cleanup_policy(argparse.Namespace(test_products_project_policies=raw))
        valid = {"mobilebuildmcp:demo:branch": self.policy(maximum=1024 ** 5, keep=100, age=8760)}
        self.assertEqual(ENGINE.cleanup_policy(argparse.Namespace(test_products_project_policies=json.dumps(valid)))["project_policies"], valid)

    def test_cli_accepts_project_policy_json(self):
        policies = {"mobilebuildmcp:demo:branch": self.policy(maximum=None)}
        args = ENGINE.build_parser().parse_args(["audit", "--test-products-project-policies", json.dumps(policies)])
        self.assertEqual(ENGINE.cleanup_policy(args)["project_policies"], policies)

    def test_live_budget_and_changed_retained_sibling_are_revalidated(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            newer = self.artifact(root, "newer", 48)
            old = self.artifact(root, "old", 72)
            policies = {"mobilebuildmcp:demo": self.policy(maximum=1, keep=1)}
            payload = {"home": str(home), "cleanup_policy": {
                "keep_latest": 0, "minimum_age_hours": 1, "project_policies": policies, "excluded_paths": [],
            }}
            item = ENGINE.inspect_build_mcp(home, project_policies=policies)[0].as_dict()
            self.assertEqual(item["path"], str(old))
            ENGINE.validate_policy_item(item, payload)
            policies["mobilebuildmcp:demo"]["maximum_bytes"] = 1024 ** 5
            with self.assertRaisesRegex(RuntimeError, "retention or completion state changed"):
                ENGINE.validate_policy_item(item, payload)
            policies["mobilebuildmcp:demo"]["maximum_bytes"] = 1
            Path(str(newer) + ENGINE.COMPLETION_SUFFIX).unlink()
            with self.assertRaisesRegex(RuntimeError, "retention or completion state changed"):
                ENGINE.validate_policy_item(item, payload)

    def test_two_item_budget_batch_revalidates_in_either_move_order(self):
        for reverse in [False, True]:
            with self.subTest(reverse=reverse), tempfile.TemporaryDirectory() as directory:
                home = Path(directory).resolve()
                root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
                newest = self.artifact(root, "keep", 24)
                older = self.artifact(root, "older", 72)
                oldest = self.artifact(root, "oldest", 96)
                maximum = ENGINE.directory_size(root) - ENGINE.directory_size(oldest) - 1
                policies = {"mobilebuildmcp:demo": self.policy(maximum=maximum, keep=1)}
                items = ENGINE.inspect_build_mcp(home, project_policies=policies)
                self.assertEqual([item.path for item in items], [str(oldest), str(older)])
                payload = {"home": str(home), "cleanup_policy": {
                    "keep_latest": 0, "minimum_age_hours": 1, "project_policies": policies, "excluded_paths": [],
                }, "candidates": [item.as_dict() for item in items]}
                audit_file = home / "audit.json"
                audit_file.write_text(json.dumps(payload))
                ids = [item.id for item in items]
                args = argparse.Namespace(confirm=ENGINE.CONFIRMATION_PHRASE, audit_file=str(audit_file),
                    ids=ids[::-1] if reverse else ids, confirm_irreversible=None, trash_dir=str(home / "Trash"))
                with mock.patch.object(ENGINE, "open_file_paths", return_value=set()), mock.patch.object(
                    ENGINE, "process_commands", return_value=()
                ), mock.patch.object(ENGINE, "validate_policy_item", wraps=ENGINE.validate_policy_item) as validate:
                    receipt = ENGINE.apply_cleanup(args)
                self.assertIsNone(receipt["failure"])
                self.assertEqual([item["id"] for item in receipt["results"]], args.ids)
                self.assertEqual(validate.call_count, 4)
                self.assertTrue(newest.exists())
                self.assertFalse(older.exists())
                self.assertFalse(oldest.exists())

    def test_approved_subset_out_of_order_never_invents_replacement_moves(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/MobileBuildMCP/workspaces/demo/test-products"
            retained = self.artifact(root, "retained", 24)
            unapproved = self.artifact(root, "unapproved", 48)
            older = self.artifact(root, "older", 72)
            oldest = self.artifact(root, "oldest", 96)
            maximum = ENGINE.directory_size(root) - ENGINE.directory_size(oldest) - ENGINE.directory_size(older) - 1
            projects = {"mobilebuildmcp:demo": self.policy(maximum=maximum, keep=1)}
            candidates = ENGINE.inspect_build_mcp(home, project_policies=projects)
            self.assertEqual([item.path for item in candidates], [str(oldest), str(older), str(unapproved)])
            payload = {"home": str(home), "cleanup_policy": {
                "keep_latest": 0, "minimum_age_hours": 1, "project_policies": projects, "excluded_paths": [],
            }, "candidates": [item.as_dict() for item in candidates]}
            audit = home / "audit.json"
            audit.write_text(json.dumps(payload))
            ids = [candidates[1].id, candidates[0].id]
            args = argparse.Namespace(confirm=ENGINE.CONFIRMATION_PHRASE, audit_file=str(audit), ids=ids,
                confirm_irreversible=None, trash_dir=str(home / "Trash"))
            with mock.patch.object(ENGINE, "open_file_paths", return_value=set()), mock.patch.object(
                ENGINE, "process_commands", return_value=()
            ):
                receipt = ENGINE.apply_cleanup(args)
            self.assertIsNone(receipt["failure"])
            self.assertEqual([item["id"] for item in receipt["results"]], ids)
            self.assertTrue(unapproved.exists())
            self.assertTrue(retained.exists())


if __name__ == "__main__":
    unittest.main()
