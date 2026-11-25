"""Hide Element on a page forced into WebKit (DEV-1019).

The app smoke's overnight `webkit-hide-element` phase. Set `ARX_SMOKE_OVERNIGHT=1` for
`make app-smoke` to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitHideElementSmoke`) lists `localhost` for WebKit and opens
`webkit-hide-element.html` there. Hide Element (⇧⌘H) opens Arx's own picker over the WebKit page;
a pick hides the banner and saves its line to the profile; after a reload the banner is hidden as
the document starts; Show takes the line out and the banner comes back on the open page without a
reload. It ends with nothing hidden, the tab back in Chromium and the WebKit list restored.
"""

import os

PAGE = "webkit-hide-element.html"
MARKER = "ARX_WEBKIT_HIDE_ELEMENT_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_HIDE_ELEMENT_SMOKE in WebKit",
    "ARX_WEBKIT_HIDE_ELEMENT_SMOKE picker open",
    "ARX_WEBKIT_HIDE_ELEMENT_SMOKE hidden and saved",
    "ARX_WEBKIT_HIDE_ELEMENT_SMOKE hidden after reload",
    "ARX_WEBKIT_HIDE_ELEMENT_SMOKE shown again",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit hide element</title>"
    "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">"
    "<style>body{font:20px system-ui;padding:48px}.arx-banner{padding:16px;background:#fde68a}</style>"
    "<div class=\"arx-banner\" data-testid=\"promo-banner\">A banner to hide</div>"
    "<p class=\"arx-keep\">This paragraph stays.</p>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_HIDE_ELEMENT_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit Hide Element smoke did not complete: " + marker)
