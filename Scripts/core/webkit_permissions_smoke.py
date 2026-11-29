"""A WebKit page's microphone and pop-ups follow the profile's site settings (DEV-1362).

The app smoke's overnight `webkit-permissions` phase. Set `ARX_SMOKE_OVERNIGHT=1` for
`make app-smoke` to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitPermissionsSmoke`) lists `localhost` for WebKit, sets the fixture's microphone to
Ask and its pop-ups to Block, and opens `webkit-permissions.html` there. The page asks for the
microphone: Arx's prompt shows and is answered Block, the page hears `NotAllowedError` and the
site's setting is Block; asked again, it's refused with no prompt. A window the page opens a while
after a script (no click) opens no tab while pop-ups are blocked, and a tab once they're allowed.
Nothing is ever granted, so macOS never asks for the microphone. The phase removes the site's
settings and opens the page's unlisted `127.0.0.1` address, which moves the tab back to Chromium.
"""

import os

PAGE = "webkit-permissions.html"
POPUP = "webkit-permissions-popup.html"
MARKER = "ARX_WEBKIT_PERMISSIONS_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_PERMISSIONS_SMOKE in WebKit",
    "ARX_WEBKIT_PERMISSIONS_SMOKE blocked",
    "ARX_WEBKIT_PERMISSIONS_SMOKE refused without a prompt",
    "ARX_WEBKIT_PERMISSIONS_SMOKE pop-up blocked",
    "ARX_WEBKIT_PERMISSIONS_SMOKE pop-up allowed",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit permissions</title>"
    "<style>body{font:24px system-ui;padding:48px}</style>"
    "<h1>WebKit permissions</h1>"
    "<script>"
    "window.askMicrophone = () => navigator.mediaDevices.getUserMedia({ audio: true })"
    ".then(stream => { stream.getTracks().forEach(track => track.stop()); document.title = 'granted'; })"
    ".catch(error => { document.title = error.name; });"
    # Long enough after the phase's script that WebKit no longer counts it as a click.
    "window.openLater = () => setTimeout(() => window.open('" + POPUP + "'), 1500);"
    "</script>"
)

POPUP_DOCUMENT = "<!doctype html><title>WebKit pop-up</title><p>A pop-up."


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    with (root / POPUP).open("x") as page:
        page.write(POPUP_DOCUMENT)
    return {"ARX_WEBKIT_PERMISSIONS_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit permissions smoke did not complete: " + marker)
