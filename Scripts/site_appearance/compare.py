"""Render the site appearance fixtures and sample their colors (DEV-1562).

    python3 -m Scripts.site_appearance.compare --out <folder> [--chromium <binary>] [--script <file.js>]

Nothing here opens a window. Each fixture in `fixtures/` is drawn:

- `webkit-light`, `webkit-dark`: a WKWebView in the light and the dark appearance, as the site
  draws itself;
- `safari`: the dark appearance with WebKit's Adaptive Dark Mode, the one Safari 27.3 uses;
- `webkit-script`: the dark appearance with `--script` run as each document starts, the way Arx
  darkens a WebKit page;
- `blink-light`, `blink-dark`, `blink-forced`: `--chromium`, a `chrome-headless-shell` binary (the
  full browser can wait on the keychain), in the light and the dark color scheme, and with Blink's
  forced darkening, which is what Arx's Chromium pages get.

Every folder gets a picture per fixture, and `report.json` gets the color under each point a
fixture marks with `data-sample`, per renderer, with what the page's own script sees.
"""

import argparse
import json
import re
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
FIXTURES = sorted((HERE / "fixtures").glob("*.html"))
WIDTH, HEIGHT = 948, 900


def read_png(path):
    """The picture's size and rows of RGB(A) bytes: 8-bit truecolor only, which both renderers write."""
    data = Path(path).read_bytes()
    position, chunks, header = 8, [], None
    while position < len(data):
        length, kind = struct.unpack(">I4s", data[position:position + 8])
        body = data[position + 8:position + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            chunks.append(body)
        position += 12 + length
    width, height, depth, color, _, _, interlace = header
    if depth != 8 or color not in (2, 6) or interlace:
        raise ValueError(f"{path}: not an 8-bit truecolor picture")
    size = 4 if color == 6 else 3
    raw, stride, rows, previous = zlib.decompress(b"".join(chunks)), width * size, [], bytearray(width * size)
    for y in range(height):
        start = y * (stride + 1)
        kind, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for x in range(stride):
            left = line[x - size] if x >= size else 0
            up = previous[x]
            corner = previous[x - size] if x >= size else 0
            if kind == 1:
                line[x] = (line[x] + left) & 255
            elif kind == 2:
                line[x] = (line[x] + up) & 255
            elif kind == 3:
                line[x] = (line[x] + (left + up) // 2) & 255
            elif kind == 4:
                estimate = left + up - corner
                near = min((abs(estimate - left), 0, left), (abs(estimate - up), 1, up), (abs(estimate - corner), 2, corner))
                line[x] = (line[x] + near[2]) & 255
        rows.append(line)
        previous = line
    return width, height, size, rows


def sample(picture, points, scale):
    _, height, size, rows = picture
    colors = {}
    for name, (x, y) in points.items():
        row = min(int(y * scale), height - 1)
        column = int(x * scale) * size
        colors[name] = list(rows[row][column:column + 3])
    return colors


def render_webkit(binary, mode, out, script=None):
    out.mkdir(parents=True, exist_ok=True)
    command = [str(binary), mode, str(out)]
    if script:
        command += ["--script", str(script)]
    subprocess.run(command + [str(fixture) for fixture in FIXTURES], check=True)
    report = {}
    for fixture in FIXTURES:
        page = json.loads((out / f"{fixture.stem}.json").read_text())
        report[fixture.stem] = {
            "samples": sample(read_png(out / f"{fixture.stem}.png"), page["points"], page["scale"]),
            "page": page["page"],
        }
    return report


def render_blink(chromium, mode, out):
    """Headless Chromium twice per fixture: once for the picture, once for the points."""
    out.mkdir(parents=True, exist_ok=True)
    settings = {
        "light": "preferredColorScheme=1",
        "dark": "preferredColorScheme=0",
        "forced": "preferredColorScheme=0,forceDarkModeEnabled=true",
    }[mode]
    report = {}
    with tempfile.TemporaryDirectory() as profile:
        common = [
            str(chromium), "--headless", f"--user-data-dir={profile}", "--use-mock-keychain", "--hide-scrollbars",
            "--force-device-scale-factor=2", f"--window-size={WIDTH},{HEIGHT}", f"--blink-settings={settings}",
            "--virtual-time-budget=4000", "--allow-file-access-from-files",
        ]
        for fixture in FIXTURES:
            picture = out / f"{fixture.stem}.png"
            subprocess.run(common + [f"--screenshot={picture}", fixture.as_uri()], check=True, capture_output=True, timeout=90)
            dom = subprocess.run(common + ["--dump-dom", fixture.as_uri()], check=True, capture_output=True, text=True, timeout=90).stdout
            points = re.search(r'data-points="([^"]*)"', dom)
            points = json.loads(points.group(1).replace("&quot;", '"')) if points else {}
            report[fixture.stem] = {"samples": sample(read_png(picture), points, 2), "page": {}}
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--chromium", type=Path, help="a chrome-headless-shell binary to draw Blink's forced darkening with")
    parser.add_argument("--script", type=Path, help="Arx's dark pages script for WebKit pages, as plain JavaScript")
    arguments = parser.parse_args()

    arguments.out.mkdir(parents=True, exist_ok=True)
    binary = arguments.out / "render_webkit"
    subprocess.run(["xcrun", "swiftc", "-O", str(HERE / "render_webkit.swift"), "-o", str(binary)], check=True)
    report = {
        "webkit-light": render_webkit(binary, "light", arguments.out / "webkit-light"),
        "webkit-dark": render_webkit(binary, "dark", arguments.out / "webkit-dark"),
        "safari": render_webkit(binary, "adaptive", arguments.out / "safari"),
    }
    if arguments.script:
        report["webkit-script"] = render_webkit(binary, "script", arguments.out / "webkit-script", arguments.script)
    if arguments.chromium:
        for mode in ("light", "dark", "forced"):
            report[f"blink-{mode}"] = render_blink(arguments.chromium, mode, arguments.out / f"blink-{mode}")
    (arguments.out / "report.json").write_text(json.dumps(report, indent="\t", sort_keys=True) + "\n")
    print(arguments.out / "report.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
