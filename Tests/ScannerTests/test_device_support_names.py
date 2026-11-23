"""DeviceSupport presentation must not change exact cleanup identities or policy."""

import dataclasses
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from test_scanner import ENGINE
from cleanup_scanner import device_catalog


class DeviceSupportNameTests(unittest.TestCase):
    def profile(self, root, folder, name, model, represented=None):
        bundle = root / (folder + ".simdevicetype")
        resources = bundle / "Contents/Resources"
        resources.mkdir(parents=True)
        (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleName": name}))
        values = {"modelIdentifier": model}
        if represented is not None:
            values["representedModelIdentifiers"] = represented
        (resources / "profile.plist").write_bytes(plistlib.dumps(values))
        return bundle

    def test_reads_apple_primary_and_represented_model_names(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.profile(root, "phone", "iPhone 15 Pro Max", "iPhone16,2")
            self.profile(root, "tablet", "iPad Pro", "iPad8,1", ["iPad8,1", "iPad8,2"])
            self.profile(root, "watch", "Apple Watch Series 6 (44mm)", "Watch6,2", ["Watch6,4"])
            names = device_catalog.device_support_model_names([root])
            self.assertEqual(names["iPhone16,2"], "iPhone 15 Pro Max")
            self.assertEqual(names["iPad8,2"], "iPad Pro")
            self.assertEqual(names["Watch6,4"], "Apple Watch Series 6 (44mm)")

    def test_names_preserve_platform_os_build_and_symbol_variant(self):
        names = {"iPhone16,2": "iPhone 15 Pro Max", "Watch6,4": "Apple Watch Series 6 (44mm)"}
        self.assertEqual(device_catalog.device_support_label("iOS", "iPhone16,2 27.2 (24B119)", names),
                         "iPhone 15 Pro Max · iOS 27.2 (24B119)")
        self.assertEqual(device_catalog.device_support_label("watchOS", "Watch6,4 26.6 (23U67) arm64e", names),
                         "Apple Watch Series 6 (44mm) · watchOS 26.6 (23U67) arm64e")

    def test_unknown_generic_and_malformed_folders_remain_honest(self):
        for folder in ("iPhone99,9 30.1 (X)", "26.6 (23U67) universal", "Local Symbols",
                       "iPhone16,2 broken", "iPhone16,20 27.2 (X)"):
            with self.subTest(folder=folder):
                self.assertEqual(device_catalog.device_support_label("iOS", folder, {"iPhone16,2": "iPhone 15 Pro Max"}),
                                 "iOS " + folder)

    def test_conflicting_names_do_not_guess_and_duplicates_are_allowed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.profile(root, "one", "Phone One", "iPhone99,1", ["iPhone99,2"])
            self.profile(root, "two", "Phone Two", "iPhone99,1")
            self.profile(root, "three", "Phone One", "iPhone99,2")
            self.assertEqual(device_catalog.device_support_model_names([root]), {"iPhone99,2": "Phone One"})

    def test_missing_unreadable_and_malformed_catalogs_do_not_fail_scan(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            broken = self.profile(root, "broken", "Phone", "iPhone99,1")
            (broken / "Contents/Resources/profile.plist").write_bytes(b"<plist><broken>")
            self.assertEqual(device_catalog.device_support_model_names([root, root / "missing"]), {})
            with mock.patch.object(Path, "iterdir", side_effect=PermissionError):
                self.assertEqual(device_catalog.device_support_model_names([root]), {})
            with mock.patch.object(Path, "open", side_effect=PermissionError):
                self.assertEqual(device_catalog.device_type_plist(broken / "Contents/Info.plist"), {})

    def test_invalid_shapes_identifiers_and_display_names_are_ignored(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.profile(root, "empty", "  ", "iPhone99,1")
            self.profile(root, "control", "Phone\nOther", "iPhone99,2")
            self.profile(root, "long", "P" * 161, "iPhone99,3")
            self.profile(root, "bad-model", "Phone", ["iPhone99,4"], "iPhone99,5")
            self.profile(root, "valid", "Phone", "iPhone99,6", [42, {}, "iPhone99,7x"])
            bundle = self.profile(root, "array-info", "Phone", "iPhone99,8")
            (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(["Phone"]))
            self.assertEqual(device_catalog.device_support_model_names([root]), {"iPhone99,6": "Phone"})

    def test_unreadable_catalog_entry_falls_back_without_aborting(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.profile(root, "phone", "Phone", "iPhone99,1")
            for failure in (PermissionError, OSError):
                with self.subTest(failure=failure), mock.patch.object(Path, "is_symlink", side_effect=failure):
                    self.assertEqual(device_catalog.device_support_model_names([root]), {})

    def test_oversized_plists_and_catalogs_are_bounded(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.profile(root, "one", "Phone One", "iPhone99,1")
            self.profile(root, "two", "Phone Two", "iPhone99,2")
            with mock.patch.object(device_catalog, "MAX_DEVICE_TYPE_PROFILES", 1):
                self.assertEqual(device_catalog.device_support_model_names([root]), {})
            with mock.patch.object(device_catalog, "MAX_DEVICE_TYPE_PLIST_BYTES", 8):
                self.assertEqual(device_catalog.device_support_model_names([root]), {})

    def test_symlinked_profile_and_plists_are_not_used(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            real = self.profile(root / "source", "phone", "Phone", "iPhone99,1")
            catalog = root / "catalog"
            catalog.mkdir()
            (catalog / "linked.simdevicetype").symlink_to(real, target_is_directory=True)
            self.assertEqual(device_catalog.device_support_model_names([catalog]), {})
            alias = root / "info.plist"
            alias.symlink_to(real / "Contents/Info.plist")
            self.assertEqual(device_catalog.device_type_plist(alias), {})

    def test_names_change_only_display_not_retention_identity_or_fingerprint(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            root = home / "Library/Developer/Xcode/iOS DeviceSupport"
            folders = ["iPhone99,1 27.0 (A)", "iPhone99,1 27.2 (B)",
                       "iPhone99,2 26.0 (C)", "iPhone99,1 26.0 (D) arm64e", "Local Symbols"]
            for folder in folders:
                (root / folder).mkdir(parents=True)
            original = ENGINE.inspect_device_support(home, model_names={})
            named = ENGINE.inspect_device_support(home, model_names={"iPhone99,1": "Same Phone", "iPhone99,2": "Same Phone"})
            for before, after in zip(original, named):
                old, new = dataclasses.asdict(before), dataclasses.asdict(after)
                old.pop("label")
                new.pop("label")
                self.assertEqual(old, new)
            by_folder = {Path(item.path).name: item for item in named}
            self.assertEqual(by_folder[folders[0]].action, "trash-path")
            for folder in folders[1:]:
                self.assertEqual(by_folder[folder].action, "report-only")
            self.assertIn("Model identifier: iPhone99,1", by_folder[folders[0]].evidence)
            self.assertEqual(by_folder[folders[0]].id, "device-support:iOS:" + folders[0])


if __name__ == "__main__":
    unittest.main()
