"""Check the theme guard with a real YAML parser and a fake OMP command."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT, OMP, YQ = sys.argv[1:4]
del sys.argv[1:4]


class ThemeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.config = self.home / ".omp/agent/config.yml"
        self.config.parent.mkdir(parents=True)
        self.calls = self.home / "calls"
        fake = self.home / "omp"
        fake.write_text(
            f"#!{sys.executable}\nimport os, sys, subprocess\nfrom pathlib import Path\n"
            "root = Path(os.environ['HOME']) / '.omp/agent'\n"
            "config = root / 'config.yml'\n"
            "if not config.exists() and (root / 'config.yaml').exists(): config = root / 'config.yaml'\n"
            "if not config.exists(): config.write_text('{}\\n')\n"
            "with open(os.environ['CALLS'], 'a') as out: out.write(sys.argv[3] + '\\n')\n"
            "subprocess.run([os.environ['YQ'], '-i', '.' + sys.argv[3] + ' = \"noctalia\"', str(config)], check=True)\n"
        )
        fake.chmod(0o755)
        self.script = self.home / "ensure-theme.sh"
        self.script.write_text(Path(SCRIPT).read_text().replace(OMP, str(fake)))
        self.env = dict(os.environ, HOME=str(self.home), CALLS=str(self.calls), YQ=YQ,
                        PATH=f"{Path(YQ).parent}:{os.environ['PATH']}")

    def run_guard(self):
        return subprocess.run(["bash", str(self.script)], env=self.env, capture_output=True, text=True)

    def test_correct_themes_do_not_start_omp_or_rewrite_settings(self):
        self.config.write_text('theme: {dark: noctalia, light: noctalia}\nother: keep\n')
        before = self.config.stat().st_mtime_ns
        result = self.run_guard()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.calls.exists())
        self.assertEqual(self.config.stat().st_mtime_ns, before)

    def test_only_incorrect_variant_is_updated(self):
        self.config.write_text('theme: {dark: noctalia, light: old}\nother: keep\n')
        result = self.run_guard()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls.read_text(), 'theme.light\n')
        self.assertIn('other: keep', self.config.read_text())
        self.assertEqual(self.run_guard().returncode, 0)
        self.assertEqual(self.calls.read_text(), 'theme.light\n')

    def test_missing_settings_are_initialized(self):
        self.assertEqual(self.run_guard().returncode, 0)
        self.assertEqual(self.calls.read_text(), 'theme.dark\ntheme.light\n')

    def test_yaml_extension_is_supported(self):
        self.config = self.config.with_suffix('.yaml')
        self.config.write_text('theme: {dark: noctalia, light: noctalia}\n')
        self.assertEqual(self.run_guard().returncode, 0)
        self.assertFalse(self.calls.exists())
        self.assertFalse(self.config.with_suffix('.yml').exists())

    def test_invalid_yaml_is_not_reported_as_success(self):
        self.config.write_text('theme: [\n')
        self.assertNotEqual(self.run_guard().returncode, 0)
        self.assertEqual(self.config.read_text(), 'theme: [\n')


if __name__ == '__main__':
    unittest.main()
