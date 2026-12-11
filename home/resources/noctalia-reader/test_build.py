import importlib.util
import json
import os
from pathlib import Path
import unittest
import zipfile


spec = importlib.util.spec_from_file_location("build", Path(__file__).with_name("build.py"))
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class BuildTests(unittest.TestCase):
    def test_refuses_missing_and_ambiguous_patch_points(self):
        for text in ["missing", "anchor anchor"]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                build.replace_once(text, "anchor", "replacement")

    def test_packaged_extension_retains_fixes_and_license_without_old_signature(self):
        with zipfile.ZipFile(os.environ["NOCTALIA_XPI"]) as archive:
            manifest = json.loads(archive.read("manifest.json"))
            self.assertEqual(manifest["browser_specific_settings"]["gecko"]["id"], "noctalia-reader@local")
            self.assertIn("nativeMessaging", manifest["permissions"])
            self.assertNotIn("update_url", manifest["browser_specific_settings"]["gecko"])
            self.assertFalse(any(name.startswith("META-INF/") for name in archive.namelist()))
            self.assertIn("Permission is hereby granted", archive.read("LICENSE-DarkReader").decode())
            self.assertIn("config/dynamic-theme-fixes.config", archive.namelist())


if __name__ == "__main__":
    unittest.main()
