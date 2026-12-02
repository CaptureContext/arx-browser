"""A WebKit page's full screen fills its tab's window (the fullscreen black window issue, #3,
and the empty tab after fullscreen issue, #4).

The app smoke's overnight `webkit-full-screen` phase. Set `ARX_SMOKE_OVERNIGHT=1` for
`make app-smoke` to run it: it opens a page in WebKit, which starts WebKit's own processes.

The app (`WebKitFullScreenSmoke`) lists `localhost` for WebKit and opens `webkit-full-screen.html`
there in a new tab, as Netflix opens in WebKit. A trusted click on Start asks for full screen on the
page's player: the main window goes into macOS full screen, the same web view fills it and no
other window opens. Escape, the page's own `document.exitFullscreen()` and another tab each put
the window back at its frame with the same page in the tab, not reloaded. Closing the tab while in
full screen ends it too.
"""

import os

PAGE = "webkit-full-screen.html"
MARKER = "ARX_WEBKIT_FULL_SCREEN_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_FULL_SCREEN_SMOKE opened in WebKit",
    "ARX_WEBKIT_FULL_SCREEN_SMOKE filled the window",
    "ARX_WEBKIT_FULL_SCREEN_SMOKE escape returned the page",
    "ARX_WEBKIT_FULL_SCREEN_SMOKE page exit returned the page",
    "ARX_WEBKIT_FULL_SCREEN_SMOKE another tab returned the page",
    "ARX_WEBKIT_FULL_SCREEN_SMOKE closing the tab ended it",
)

# The title the app waits for, `WebKitFullScreenSmoke.title`.
DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit Full Screen</title>"
    "<style>body{font:24px system-ui;margin:0;padding:32px}"
    "#start{position:absolute;left:32px;top:32px;width:240px;height:64px;font:24px system-ui}"
    "#player{position:absolute;left:32px;top:140px;width:320px;height:180px;background:#123}</style>"
    "<button id=\"start\">Start</button>"
    "<div id=\"player\">Player</div>"
    "<script>"
    "window.arxLoad = String(Math.random());"
    "window.arxRequests = 0;"
    "document.getElementById('start').addEventListener('click', () => {"
    " window.arxRequests += 1;"
    " document.getElementById('player').requestFullscreen().catch(() => {});"
    "});"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_FULL_SCREEN_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit full-screen smoke did not complete: " + marker)
