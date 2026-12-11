import importlib.util
import io
import json
import os
from pathlib import Path
import select
import struct
import subprocess
import sys
import tempfile
import unittest


spec = importlib.util.spec_from_file_location("host", Path(__file__).with_name("host.py"))
host = importlib.util.module_from_spec(spec)
spec.loader.exec_module(host)


class PaletteTests(unittest.TestCase):
    def css(self):
        return ":root {\n" + "\n".join(
            f"--noctalia-{name}: #99b6F2;" for name in host.COLOR_NAMES
        ) + "\n}"

    def test_reads_only_allowlisted_hex_colors(self):
        colors = host.parse_palette(self.css() + "\n--noctalia-unrelated: #123456;")
        self.assertEqual(set(colors), set(host.COLOR_NAMES))
        self.assertEqual(set(colors.values()), {"#99b6f2"})

    def test_rejects_partial_write(self):
        with self.assertRaises(ValueError):
            host.parse_palette(self.css().replace("--noctalia-primary:", "--other:"))

    def test_rejects_css_injection_and_duplicate_tokens(self):
        for css in [
            self.css().replace("#99b6F2", "red; background: url(https://example.invalid)", 1),
            self.css() + "\n--noctalia-primary: #112233;",
        ]:
            with self.subTest(css=css), self.assertRaises(ValueError):
                host.parse_palette(css)

    def test_native_message_has_byte_length_prefix(self):
        output = io.BytesIO()
        colors = host.parse_palette(self.css())
        host.send_palette(output, colors)
        framed = output.getvalue()
        self.assertEqual(struct.unpack("=I", framed[:4])[0], len(framed[4:]))
        self.assertEqual(json.loads(framed[4:]), {"colors": colors})

    def test_process_updates_palette_and_exits_when_browser_disconnects(self):
        with tempfile.TemporaryDirectory() as home:
            palette = Path(home) / ".config/zen/1.default/chrome/noctalia-content.css"
            palette.parent.mkdir(parents=True)
            palette.write_text(self.css())
            process = subprocess.Popen(
                [sys.executable, str(Path(__file__).with_name("host.py"))],
                env={**os.environ, "HOME": home},
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            try:
                def receive():
                    self.assertTrue(select.select([process.stdout], [], [], 5)[0], "native message timed out")
                    length = struct.unpack("=I", process.stdout.read(4))[0]
                    return json.loads(process.stdout.read(length))["colors"]

                self.assertEqual(receive()["primary"], "#99b6f2")
                palette.write_text(":root { --noctalia-primary: #112233; }")
                self.assertFalse(select.select([process.stdout], [], [], 1.2)[0], "partial writes must not replace last good palette")
                palette.write_text(self.css().replace("#99b6F2", "#112233"))
                self.assertEqual(receive()["primary"], "#112233")
                process.stdin.close()
                self.assertEqual(process.wait(timeout=3), 0)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                for stream in [process.stdin, process.stdout, process.stderr]:
                    stream.close()


if __name__ == "__main__":
    unittest.main()
