"""Exercise file safety without downloading a model or running inference."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(sys.argv.pop(1)).resolve()


class TranscribeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "каталог.v1"
        self.root.mkdir()
        self.source = self.root / "речь с пробелом;$(false).wav"
        self.source.write_bytes(b"original")
        self.target = self.source.with_suffix(".txt")
        binaries = Path(self.temp.name) / "bin"
        binaries.mkdir()
        for name, body in {
            "ffmpeg": 'import sys\nif os.environ.get("MODE") == "decode-error": sys.exit(1)\nPath(sys.argv[-1]).write_bytes(b"audio")\n',
            "whisper-cli": 'import sys\nif os.environ.get("MODE") == "engine-error": sys.exit(1)\nout = Path(sys.argv[sys.argv.index("-of") + 1] + ".txt")\nout.write_text(" \\n" if os.environ.get("MODE") == "empty" else "Привет, мир!\\n")\nif os.environ.get("MODE") == "collision": Path(os.environ["TARGET"]).write_text("other writer")\nif os.environ.get("MODE") == "directory-collision": Path(os.environ["TARGET"]).mkdir()\n',
            "notify-send": "raise SystemExit(1)\n",
        }.items():
            binary = binaries / name
            binary.write_text(f"#!{sys.executable}\nimport os\nfrom pathlib import Path\n{body}")
            binary.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{binaries}:{os.environ['PATH']}", TARGET=str(self.target))

    def run_script(self, mode="ok", args=None):
        result = subprocess.run(
            ["bash", str(SCRIPT), *(args if args is not None else [str(self.source)])],
            env=dict(self.env, MODE=mode), capture_output=True, text=True,
        )
        self.assertEqual(self.source.read_bytes(), b"original")
        self.assertFalse(list(self.root.glob(".whisper.*")))
        return result

    def test_success_is_private_and_notifications_are_optional(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.read_text(), "Привет, мир!\n")
        self.assertEqual(self.target.stat().st_mode & 0o777, 0o600)

    def test_existing_output_is_not_overwritten(self):
        self.target.write_text("keep")
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertEqual(self.target.read_text(), "keep")

    def test_dangling_symlink_is_not_followed(self):
        missing = self.root / "missing"
        self.target.symlink_to(missing)
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertTrue(self.target.is_symlink())
        self.assertFalse(missing.exists())

    def test_errors_do_not_publish_output(self):
        for mode in ("decode-error", "engine-error", "empty"):
            with self.subTest(mode=mode):
                self.assertNotEqual(self.run_script(mode).returncode, 0)
                self.assertFalse(self.target.exists())

    def test_concurrent_writer_is_not_overwritten(self):
        self.assertNotEqual(self.run_script("collision").returncode, 0)
        self.assertEqual(self.target.read_text(), "other writer")

    def test_concurrent_directory_is_not_written_into(self):
        self.assertNotEqual(self.run_script("directory-collision").returncode, 0)
        self.assertEqual(list(self.target.iterdir()), [])

    def test_extensionless_file_in_dotted_directory(self):
        self.source = self.source.with_name("запись")
        self.source.write_bytes(b"original")
        self.target = self.source.with_suffix(".txt")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.target.is_file())

    def test_invalid_arguments_fail(self):
        for args in ([], [str(self.root / "missing.wav")], [str(self.source), str(self.source)]):
            with self.subTest(args=args):
                self.assertNotEqual(self.run_script(args=args).returncode, 0)


if __name__ == "__main__":
    unittest.main()
