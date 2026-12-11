"""Exercise the generated recolorer in an isolated home and tiny Tela fixture."""

import concurrent.futures
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


SCRIPT, TELA = sys.argv[1:3]
del sys.argv[1:3]
NAME = 'Tela-circle-noctalia'
SVG = '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="{}"/></svg>'


class RecolorTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.data = self.home / 'data'
        self.output = self.data / 'icons' / NAME
        self.accent = self.home / 'cache/noctalia/icon-accent'
        self.accent.parent.mkdir(parents=True)
        self.accent.write_text('#112233\ndark\n')
        tela = self.home / 'tela'
        for variant in ('Tela-circle-dark', 'Tela-circle-light', 'Tela-circle'):
            base = tela / 'share/icons' / variant
            for directory in ('scalable/apps', 'scalable/places', 'scalable/devices', '32/devices', '16/places'):
                (base / directory).mkdir(parents=True)
            (base / 'index.theme').write_text('[Icon Theme]\nName=Tela\nInherits=hicolor\nDirectories=scalable/apps\n')
            (base / 'scalable/apps/known.svg').write_text(SVG.format('#5294e2'))
            (base / 'scalable/places/folder.svg').write_text(SVG.format('#5294e2'))
        self.apps = self.data / 'applications'
        self.apps.mkdir(parents=True)
        (self.apps / 'known.desktop').write_text('[Desktop Entry]\nIcon=known\n')
        self.profile = self.home / '.nix-profile'
        self.profile_a = self.home / 'profile-a'
        self.profile_b = self.home / 'profile-b'
        for p in (self.profile_a, self.profile_b):
            (p / 'share/applications').mkdir(parents=True)
        self.profile.symlink_to(self.profile_a, target_is_directory=True)
        text = Path(SCRIPT).read_text().replace(TELA, str(tela))
        # Never inspect the host's system profiles in a sandboxed test.
        for original in ('"/etc/profiles/per-user/$(id -un)/share"', '/run/current-system/sw/share'):
            self.assertIn(original, text)
            text = text.replace(original, str(self.home / 'absent-system-profile'))
        self.script = self.home / 'recolor.sh'
        self.script.write_text(text)
        self.env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.data),
                        XDG_CACHE_HOME=str(self.home / 'cache'), XDG_DATA_DIRS='')

    def run_recolor(self, script=None):
        result = subprocess.run(['bash', str(script or self.script)], env=self.env,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        return (self.output / '.fingerprint').read_text()

    def test_unchanged_inputs_do_not_rebuild(self):
        fingerprint = self.run_recolor()
        before = (self.output / 'index.theme').stat().st_mtime_ns
        self.assertEqual(self.run_recolor(), fingerprint)
        self.assertEqual((self.output / 'index.theme').stat().st_mtime_ns, before)

    def test_color_and_mode_changes_rebuild(self):
        before = self.run_recolor()
        self.accent.write_text('#aabbcc\nlight\n')
        self.assertNotEqual(self.run_recolor(), before)
        self.assertIn('#aabbcc', (self.output / 'scalable/places/folder.svg').read_text())
        self.assertIn('Tela-circle-light', (self.output / 'index.theme').read_text())

    def test_duplicate_and_irrelevant_data_dirs_do_not_rebuild(self):
        before = self.run_recolor()
        irrelevant = self.home / 'irrelevant'
        irrelevant.mkdir()
        self.env['XDG_DATA_DIRS'] = f'{self.data}:{self.profile}/share:{irrelevant}'
        self.assertEqual(self.run_recolor(), before)

    def test_desktop_content_change_with_preserved_timestamp_rebuilds(self):
        before = self.run_recolor()
        desktop = self.apps / 'known.desktop'
        timestamp = desktop.stat().st_mtime_ns
        desktop.write_text('[Desktop Entry]\nIcon=other\n')
        os.utime(desktop, ns=(timestamp, timestamp))
        self.assertNotEqual(self.run_recolor(), before)

    def test_profile_target_change_rebuilds(self):
        before = self.run_recolor()
        self.profile.unlink()
        self.profile.symlink_to(self.profile_b, target_is_directory=True)
        self.assertNotEqual(self.run_recolor(), before)

    def test_local_icon_content_change_rebuilds(self):
        icon = self.data / 'icons/hicolor/scalable/apps/local.svg'
        icon.parent.mkdir(parents=True)
        icon.write_text(SVG.format('#abcdef'))
        before = self.run_recolor()
        icon.write_text(SVG.format('#123456'))
        self.assertNotEqual(self.run_recolor(), before)

    def test_missing_output_is_restored(self):
        self.run_recolor()
        shutil.rmtree(self.output)
        self.run_recolor()
        self.assertTrue((self.output / 'index.theme').is_file())

    def test_new_recipe_path_rebuilds(self):
        before = self.run_recolor()
        updated = self.script.with_name('updated-recolor.sh')
        updated.write_text(self.script.read_text())
        self.assertNotEqual(self.run_recolor(updated), before)

    def test_concurrent_calls_publish_one_complete_theme(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            fingerprints = list(pool.map(lambda _: self.run_recolor(), range(2)))
        self.assertEqual(fingerprints[0], fingerprints[1])
        self.assertTrue((self.output / 'scalable/places/folder.svg').is_file())
        self.assertFalse([p for p in self.output.parent.glob(f'.{NAME}.*') if p.is_dir()])


if __name__ == '__main__':
    unittest.main()
