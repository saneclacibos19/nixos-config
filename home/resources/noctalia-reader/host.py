"""Read-only, push-only native host; never accepts paths or commands from pages."""

import json
from pathlib import Path
import re
import select
import struct
import sys


COLOR_NAMES = (
    "surface", "on_surface", "on_surface_variant", "surface_container_low",
    "surface_container", "surface_container_high", "surface_container_highest",
    "primary", "on_primary", "primary_container", "outline", "outline_variant",
)
PALETTE_PATHS = (Path.home() / ".config/zen/1.default/chrome/noctalia-content.css",)
MAX_BYTES = 65536


def parse_palette(css):
    colors = {}
    for name, value in re.findall(r"--noctalia-([a-z_]+)\s*:\s*([^;{}]+);", css):
        if name not in COLOR_NAMES:
            continue
        value = value.strip()
        if name in colors or not re.fullmatch(r"#[0-9a-fA-F]{6}", value):
            raise ValueError("Invalid or duplicate palette color")
        colors[name] = value.lower()
    if set(colors) != set(COLOR_NAMES):
        raise ValueError("Incomplete palette")
    return colors


def send_palette(output, colors):
    data = json.dumps({"colors": colors}, separators=(",", ":")).encode("utf-8")
    output.write(struct.pack("=I", len(data)) + data)
    output.flush()


def main():
    previous = None
    last_error = None
    while True:
        try:
            path = next((p for p in PALETTE_PATHS if p.exists()), PALETTE_PATHS[0])
            with path.open("rb") as source:
                data = source.read(MAX_BYTES + 1)
            if len(data) > MAX_BYTES:
                raise ValueError("Palette file exceeds size limit")
            colors = parse_palette(data.decode("utf-8"))
            if colors != previous:
                send_palette(sys.stdout.buffer, colors)
                previous = colors
            last_error = None
        except (OSError, ValueError) as error:
            if str(error) != last_error:
                print(f"Noctalia Reader: {error}", file=sys.stderr, flush=True)
                last_error = str(error)
        # The browser closes stdin on disconnect. Unexpected input is refused.
        if select.select([sys.stdin.buffer], [], [], 1)[0]:
            return


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:
        sys.exit(0)
