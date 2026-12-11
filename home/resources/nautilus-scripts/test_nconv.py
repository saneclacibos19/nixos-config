"""Check ASR dispatch and failure reporting without invoking either model."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(sys.argv.pop(1)).resolve()


class DispatchTests(unittest.TestCase):
    def test_both_engines_report_success_and_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "речь с пробелом.wav"
            source.write_bytes(b"original")
            binaries = root / "bin"
            binaries.mkdir()
            for name in ("transcribe", "transcribe-whisper", "notify-send"):
                executable = binaries / name
                executable.write_text(
                    f"#!{sys.executable}\nimport os, sys\nfrom pathlib import Path\n"
                    "if Path(sys.argv[0]).name == 'notify-send': sys.exit(1)\n"
                    "Path(os.environ['CALLED']).write_text(Path(sys.argv[0]).name)\n"
                    "assert Path(sys.argv[1]).read_bytes() == b'original'\n"
                    "sys.exit(int(os.environ['FAIL']))\n"
                )
                executable.chmod(0o755)
            for action, engine in (("stt", "transcribe"), ("stt-whisper", "transcribe-whisper")):
                for fail in (0, 1):
                    with self.subTest(action=action, fail=fail):
                        result = subprocess.run(
                            ["bash", str(SCRIPT), action, "-", str(source)],
                            env=dict(os.environ, PATH=f"{binaries}:{os.environ['PATH']}",
                                     XDG_RUNTIME_DIR=str(root), CALLED=str(root / "called"), FAIL=str(fail)),
                            capture_output=True, text=True,
                        )
                        self.assertEqual(result.returncode, fail, result.stderr)
                        self.assertEqual((root / "called").read_text(), engine)
                        self.assertEqual(source.read_bytes(), b"original")


if __name__ == "__main__":
    unittest.main()
