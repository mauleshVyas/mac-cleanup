"""Application inventory must never confer generic cleanup authority."""
import plistlib
import tempfile
import unittest
from pathlib import Path

from test_scanner import ENGINE


class InstalledAppTests(unittest.TestCase):
    def test_both_roots_include_small_apps_without_a_top_fifty_cutoff(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            shared, personal = home / "Shared", home / "Applications"
            for index in range(52):
                root = shared if index % 2 else personal
                info = root / f"Small{index}.app" / "Contents" / "Info.plist"
                info.parent.mkdir(parents=True)
                info.write_bytes(plistlib.dumps({"CFBundlePackageType": "APPL", "CFBundleIdentifier": f"example.tool{index}"}))
            (shared / "Alias.app").symlink_to(personal / "Small0.app")
            (shared / "Plain.app").touch()
            (shared / "Xcode-beta.app").mkdir()
            (shared / "Nested" / "Inner.app").mkdir(parents=True)
            rows = ENGINE.inspect_installed_apps(home, shared)
            self.assertEqual({row.identifier for row in rows}, {f"example.tool{i}" for i in range(52)})
            self.assertTrue(all(row.action == "report-only" and row.risk == "preserve" and row.fingerprint for row in rows))

    def test_corrupt_package_and_redirected_user_root_do_not_hide_valid_apps(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory).resolve()
            shared = home / "Shared"
            for name, data in [("Broken", b"<?xml version='1.0'?><plist><dict>"),
                               ("Valid", plistlib.dumps({"CFBundlePackageType": "APPL", "CFBundleIdentifier": "example.valid"}))]:
                info = shared / (name + ".app") / "Contents" / "Info.plist"
                info.parent.mkdir(parents=True)
                info.write_bytes(data)
            (home / "Applications").symlink_to(shared)
            rows = ENGINE.inspect_installed_apps(home, shared)
            self.assertEqual([r.identifier for r in rows], ["example.valid"])
