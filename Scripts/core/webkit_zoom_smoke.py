"""A WebKit page's zoom is its site's, kept in the profile's site settings (DEV-1360).

The app smoke's overnight `webkit-zoom` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitZoomSmoke`) lists `localhost` for WebKit and opens `webkit-zoom.html` there. Zoom
In sets the page to the next level and writes it to the profile's site settings for `localhost`;
a change from Settings reaches the open page, whose CSS viewport narrows by as much; Reset Zoom
returns it to the default; and with a level stored while the tab is in Chromium, the next WebKit
page opens at it. It ends with the level removed and the tab back in Chromium.
"""

import os

PAGE = "webkit-zoom.html"
MARKER = "ARX_WEBKIT_ZOOM_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_ZOOM_SMOKE in WebKit",
    "ARX_WEBKIT_ZOOM_SMOKE remembered",
    "ARX_WEBKIT_ZOOM_SMOKE followed the site",
    "ARX_WEBKIT_ZOOM_SMOKE reset",
    "ARX_WEBKIT_ZOOM_SMOKE applied on load",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit zoom</title>"
    "<meta name=\"viewport\" content=\"width=device-width\">"
    "<style>body{font:24px system-ui;padding:48px}</style>"
    "<h1>WebKit zoom</h1>"
    "<p>This page grows and shrinks with the site's zoom.</p>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_ZOOM_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit zoom smoke did not complete: " + marker)
