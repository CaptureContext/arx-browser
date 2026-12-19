"""Render the site appearance fixtures and sample their colors (DEV-1562).

    python3 -m Scripts.site_appearance.compare --out <folder> [--chromium <binary>] [--script <file.js>]

Nothing here opens a window. Each fixture in `fixtures/` is drawn:

- `webkit-light`, `webkit-dark`: a WKWebView in the light and the dark appearance, as the site
  draws itself;
- `safari`: the dark appearance with WebKit's Adaptive Dark Mode, the one Safari 27.3 uses;
- `webkit-script`: the dark appearance with `--script` run as each document starts, the way Arx
  darkens a WebKit page;
- `blink-light`, `blink-dark`, `blink-forced`: `--chromium`, a `chrome-headless-shell` binary, in
  the light and the dark color scheme, and with Blink's forced darkening, which is what Arx's
  Chromium pages get. One browser is started for each of the three, with the flags that keep it
  from asking or notifying anything (`QUIET`), driven over its DevTools pipe and quit when its
  fixtures are drawn. Only the headless shell is taken: the full browser is an app with a Dock
  icon, a keychain prompt and notifications.

Every folder gets a picture per fixture, and `report.json` gets the color under each point a
fixture marks with `data-sample`, per renderer, with what the page's own script sees.
"""

import argparse
import base64
import fcntl
import json
import os
import select
import struct
import subprocess
import sys
import tempfile
import time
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


# Nothing of a headless Chromium may reach the person at the Mac: no keychain prompt, no
# notification, no first-run or default-browser question, no update or background request.
QUIET = [
    "--use-mock-keychain", "--password-store=basic", "--disable-notifications", "--no-first-run",
    "--no-default-browser-check", "--disable-background-networking", "--disable-component-update",
]


class Chromium:
    """One headless Chromium, driven over its DevTools pipe, until `close()`.

    The pipe is file descriptors 3 and 4 of the browser, with a NUL after each JSON message, so
    no port is opened and nothing but the standard library is needed.
    """

    def __init__(self, binary, profile, settings):
        to_browser, from_browser = os.pipe(), os.pipe()
        # Clear of 3 and 4, which the shell is about to assign.
        read_end = fcntl.fcntl(to_browser[0], fcntl.F_DUPFD, 10)
        write_end = fcntl.fcntl(from_browser[1], fcntl.F_DUPFD, 10)
        os.close(to_browser[0])
        os.close(from_browser[1])
        self.outbound, self.inbound = to_browser[1], from_browser[0]
        self.buffer, self.serial = b"", 0
        self.process = subprocess.Popen(
            [
                "/bin/sh", "-c", f'exec "$0" "$@" 3<&{read_end} 4>&{write_end}', str(binary),
                "--headless", "--remote-debugging-pipe", f"--user-data-dir={profile}", *QUIET, "--hide-scrollbars",
                "--force-device-scale-factor=2", f"--window-size={WIDTH},{HEIGHT}", f"--blink-settings={settings}",
                "--allow-file-access-from-files",
            ],
            pass_fds=(read_end, write_end), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        os.close(read_end)
        os.close(write_end)
        target = self.call("Target.createTarget", {"url": "about:blank"})["targetId"]
        self.session = self.call("Target.attachToTarget", {"targetId": target, "flatten": True})["sessionId"]
        self.call("Page.enable", session=self.session)
        self.call(
            "Emulation.setDeviceMetricsOverride",
            {"width": WIDTH, "height": HEIGHT, "deviceScaleFactor": 2, "mobile": False},
            session=self.session,
        )

    def message(self, deadline):
        while b"\0" not in self.buffer:
            if not select.select([self.inbound], [], [], max(deadline - time.monotonic(), 0))[0]:
                raise TimeoutError("headless Chromium did not answer")
            chunk = os.read(self.inbound, 1 << 16)
            if not chunk:
                raise RuntimeError("headless Chromium quit")
            self.buffer += chunk
        text, _, self.buffer = self.buffer.partition(b"\0")
        return json.loads(text)

    def call(self, method, parameters=None, session=None, timeout=30):
        self.serial += 1
        request = {"id": self.serial, "method": method, "params": parameters or {}}
        if session:
            request["sessionId"] = session
        os.write(self.outbound, json.dumps(request).encode() + b"\0")
        deadline = time.monotonic() + timeout
        while True:
            answer = self.message(deadline)
            if answer.get("id") == self.serial:
                if "error" in answer:
                    raise RuntimeError(f"{method}: {answer['error']}")
                return answer["result"]

    def wait(self, event, timeout=30):
        deadline = time.monotonic() + timeout
        while self.message(deadline).get("method") != event:
            pass

    def render(self, fixture, picture):
        """Draws `fixture`, saves its picture and returns the points it marks."""
        self.call("Page.navigate", {"url": fixture.as_uri()}, session=self.session)
        self.wait("Page.loadEventFired")
        # A fixture that changes its theme late does so within a second of loading.
        time.sleep(1.5)
        points = self.call(
            "Runtime.evaluate",
            {"expression": "JSON.stringify(window.__samplePoints ? window.__samplePoints() : {})", "returnByValue": True},
            session=self.session,
        )["result"]["value"]
        shot = self.call("Page.captureScreenshot", {"format": "png"}, session=self.session)["data"]
        picture.write_bytes(base64.b64decode(shot))
        return json.loads(points)

    def close(self):
        try:
            self.call("Browser.close", timeout=5)
        except (OSError, RuntimeError, TimeoutError):
            pass
        try:
            self.process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        os.close(self.outbound)
        os.close(self.inbound)


def render_blink(chromium, mode, out):
    """One headless Chromium for the mode's fixtures, quit when they are drawn."""
    out.mkdir(parents=True, exist_ok=True)
    settings = {
        "light": "preferredColorScheme=1",
        "dark": "preferredColorScheme=0",
        "forced": "preferredColorScheme=0,forceDarkModeEnabled=true",
    }[mode]
    report = {}
    with tempfile.TemporaryDirectory() as profile:
        browser = Chromium(chromium, profile, settings)
        try:
            for fixture in FIXTURES:
                picture = out / f"{fixture.stem}.png"
                points = browser.render(fixture, picture)
                report[fixture.stem] = {"samples": sample(read_png(picture), points, 2), "page": {}}
        finally:
            browser.close()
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
        if "headless" not in arguments.chromium.name:
            parser.error("--chromium takes a chrome-headless-shell binary, not a browser app")
        for mode in ("light", "dark", "forced"):
            report[f"blink-{mode}"] = render_blink(arguments.chromium, mode, arguments.out / f"blink-{mode}")
    (arguments.out / "report.json").write_text(json.dumps(report, indent="\t", sort_keys=True) + "\n")
    print(arguments.out / "report.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
