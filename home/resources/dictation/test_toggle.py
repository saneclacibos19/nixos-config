"""Run the packaged toggle with fake systemd/window/clipboard commands, no microphone."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(sys.argv.pop(1)).read_text()
SYSTEMCTL = sys.argv.pop(1)
STUB = r'''#!PYTHON
import json, os, sys
from pathlib import Path
root = Path(os.environ['TEST_ROOT'])
state = root / 'run/dictate'
mode = os.environ.get('TEST_MODE', 'normal')
name, args = Path(sys.argv[0]).name, sys.argv[1:]
with (root / 'calls').open('a') as log:
    log.write(json.dumps([name, *args]) + '\n')
if name == 'systemctl':
    unit = args[-1]
    if 'is-active' in args:
        if unit == 'dictate-osd': sys.exit(0)
        if unit == 'dictate-asr' and (state / 'recording.done').exists():
            (root / 'dictate-asr').unlink(missing_ok=True)
            if mode == 'cancel-during': (state / 'cancel').touch()
            elif mode == 'error': (state / 'asr.error').write_text('error')
            else: (state / 'transcript').write_text('проверенный текст')
            (state / 'asr.done').touch()
        sys.exit(0 if (root / unit).exists() else 3)
    if 'stop' in args:
        for unit in ('dictate-rec', 'dictate-asr'):
            if unit in args: (root / unit).unlink(missing_ok=True)
elif name == 'systemd-run':
    if '--unit=dictate-rec' in args:
        (root / 'dictate-rec').touch()
        (state / 'recording.wav').write_bytes(b'x' * (500 if mode == 'short' else 16000))
        if mode == 'cancel-start': (state / 'cancel').touch()
    if '--unit=dictate-asr' in args:
        if mode == 'start-error': sys.exit(1)
        (root / 'dictate-asr').touch()
elif name == 'niri':
    print(json.dumps({'id': 2 if mode == 'focus-changed' and (state / 'recording.wav').exists() else 1, 'app_id': 'test'}))
'''


class ToggleChecks(unittest.TestCase):
    def scenario(self, mode='normal', cancel=False):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        (root / 'run').mkdir()
        (root / 'config/niri').mkdir(parents=True)
        fake = root / 'bin'
        fake.mkdir()
        script = SCRIPT.replace(SYSTEMCTL, str(fake / 'systemctl'))
        replacements = {'systemd-run --': 'systemd-run', 'niri msg': 'niri',
                        'notify-send -': 'notify-send', 'wl-copy --': 'wl-copy',
                        'whisper-paste "$text"': 'whisper-paste'}
        for prefix, name in replacements.items():
            script = script.replace(prefix, str(fake / name) + prefix[len(name):])
        for name in ['systemctl', 'systemd-run', 'niri', 'notify-send', 'wl-copy', 'whisper-paste']:
            path = fake / name
            path.write_text(STUB.replace('PYTHON', sys.executable, 1))
            path.chmod(0o700)
        toggle = root / 'dictate'
        toggle.write_text(script)
        toggle.chmod(0o700)
        env = {**os.environ, 'TEST_ROOT': str(root), 'TEST_MODE': mode,
               'XDG_RUNTIME_DIR': str(root / 'run'), 'XDG_CONFIG_HOME': str(root / 'config')}
        first = subprocess.run([str(toggle)], env=env, capture_output=True, text=True, timeout=10)
        if mode in ('start-error', 'cancel-start'):
            self.assertEqual(first.returncode, 1 if mode == 'start-error' else 0)
        else:
            self.assertEqual(first.returncode, 0, first.stderr)
            calls = (root / 'calls').read_text()
            self.assertNotIn('whisper-paste', calls)
            self.assertTrue((root / 'dictate-rec').exists())
            second = subprocess.run([str(toggle), *(['cancel'] if cancel else [])], env=env, capture_output=True, text=True, timeout=10)
            self.assertEqual(second.returncode, 1 if mode == 'error' else 0, second.stderr)
        self.assertFalse((root / 'dictate-rec').exists())
        self.assertFalse((root / 'dictate-asr').exists())
        self.assertEqual((root / 'run/dictate/status').read_text().strip(), 'idle')
        self.assertEqual((root / 'config/niri/dictate.kdl').read_text(), '')
        return [json.loads(line) for line in (root / 'calls').read_text().splitlines()]

    def test_normal_flow_inserts_once_after_stop(self):
        calls = self.scenario()
        self.assertEqual([c for c in calls if c[0] == 'whisper-paste'], [['whisper-paste', 'проверенный текст']])
        self.assertTrue(any(c[0] == 'systemd-run' and '--unit=dictate-asr' in c for c in calls))

    def test_short_cancel_and_failure_never_paste(self):
        for mode, cancel in [('short', False), ('normal', True), ('cancel-during', False), ('error', False), ('start-error', False)]:
            with self.subTest(mode=mode, cancel=cancel):
                calls = self.scenario(mode, cancel)
                self.assertFalse(any(c[0] == 'whisper-paste' for c in calls))

    def test_changed_focus_only_copies(self):
        calls = self.scenario('focus-changed')
        self.assertTrue(any(c[0] == 'wl-copy' for c in calls))
        self.assertFalse(any(c[0] == 'whisper-paste' for c in calls))

    def test_cancel_during_start_does_not_leave_microphone_running(self):
        self.scenario('cancel-start')


if __name__ == '__main__':
    unittest.main()
