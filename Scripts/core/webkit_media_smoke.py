"""A WebKit page's media among Arx's media sources (DEV-1366).

The app smoke's overnight `webkit-media` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitMediaSmoke`) lists `localhost` for WebKit and opens `webkit-media.html` there. The
page builds a muted two-minute WAV clip in script and plays it from a `blob:` address: the
fixture server answers no byte ranges, which WebKit's media loader needs for an HTTP address. The
phase finds the page's media among the media sources with its Media Session title, in the
sidebar's player list, pauses and plays it through the media controls, and ends by opening the
page's unlisted `127.0.0.1` address, which moves the tab back to Chromium and drops the source.
"""

import os

PAGE = "webkit-media.html"
MARKER = "ARX_WEBKIT_MEDIA_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_MEDIA_SMOKE in WebKit",
    "ARX_WEBKIT_MEDIA_SMOKE listed",
    "ARX_WEBKIT_MEDIA_SMOKE paused and played",
    "ARX_WEBKIT_MEDIA_SMOKE gone with the page",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit media page</title>"
    "<audio id=\"clip\" muted></audio>"
    "<script>"
    "const rate = 8000, seconds = 120, samples = rate * seconds;"
    "const bytes = new Uint8Array(44 + samples);"
    "const view = new DataView(bytes.buffer);"
    "const text = (at, value) => { for (let i = 0; i < value.length; i++) bytes[at + i] = value.charCodeAt(i); };"
    "text(0, 'RIFF'); view.setUint32(4, 36 + samples, true); text(8, 'WAVEfmt ');"
    "view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 1, true);"
    "view.setUint32(24, rate, true); view.setUint32(28, rate, true); view.setUint16(32, 1, true);"
    "view.setUint16(34, 8, true); text(36, 'data'); view.setUint32(40, samples, true);"
    "bytes.fill(128, 44);"
    "const clip = document.getElementById('clip');"
    "clip.src = URL.createObjectURL(new Blob([bytes], { type: 'audio/wav' }));"
    "navigator.mediaSession.metadata = new MediaMetadata({ title: 'Arx WebKit clip', artist: 'Arx' });"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_MEDIA_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit media smoke did not complete: " + marker)
