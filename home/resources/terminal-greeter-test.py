"""Run with the generated programs.bash.initExtra file as the sole argument."""
import json
import pathlib
import re
import subprocess
import sys
import tempfile
from fractions import Fraction

script = pathlib.Path(sys.argv[1]).read_text()
magick = re.search(r"(/nix/store/\S+/bin/magick)", script)[1]
generation = re.search(r"(?ms)^\s*dir=.*?(?=^\s*clear$)", script)[0]

with tempfile.TemporaryDirectory(prefix="greeter-test-") as tmp:
    for width in (240, 600):
        subprocess.run(
            ["bash", "-euc", "greet() {\n" + generation + "\n}; greet"],
            env={"PATH": "/run/current-system/sw/bin", "HOME": tmp,
                 "XDG_CACHE_HOME": tmp, "target": str(width), "c1": "#cb9168"},
            check=True,
        )
        files = list(pathlib.Path(tmp).glob(f"ascii-greeter/{width}-*.gif"))
        assert len(files) == 1, "Expected a cached reveal animation"
        frames = json.loads(subprocess.check_output(
            [magick, str(files[0]), "json:"], text=True))
        assert len(frames) == 60
        assert sum(Fraction(*map(int, f["image"]["delay"].split("x")))
                   for f in frames) == 3
        masks = []
        for frame in (0, 29, 59):
            rgba = subprocess.check_output(
                [magick, f"{files[0]}[{frame}]", "-depth", "8", "rgba:-"])
            alpha = rgba[3::4]
            assert set(alpha) <= {0, 255}, "Letters must not be translucent"
            masks.append(sum(a != 0 for a in alpha))
            assert all(rgba[i:i+3] == bytes.fromhex("cb9168")
                       for i in range(0, len(rgba), 4) if rgba[i+3])
        assert masks[0] == 0 < masks[1] < masks[2], masks
        png = files[0].with_suffix(".png")
        assert alpha == subprocess.check_output(
            [magick, str(png), "-alpha", "extract", "-depth", "8", "gray:-"]), "Last frame must show the complete lettering"
        print(f"{width}px: 3-second reveal, opaque themed letters, transparent background")

assert "--loop 1" in script, "Animation must play only once"
