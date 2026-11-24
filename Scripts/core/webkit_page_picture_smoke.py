"""Page PiP for a WebKit page (DEV-1182).

The app smoke's overnight `webkit-page-picture` phase. Set `ARX_SMOKE_OVERNIGHT=1` for
`make app-smoke` to run it: it opens a page in WebKit, which starts WebKit's own processes.

The app (`WebKitPagePictureSmoke`) lists `localhost` for WebKit and opens `webkit-page-picture.html`
there in a new tab. The page keeps a random load marker and a counter, so a reload shows. The
Picture in Picture command floats the tab: the same WebKit view moves into Page PiP's window, whose
header has the page's address, and the floating window's site menu describes a WebKit page. A
click in the page counts up while it floats. Return to Tab puts it back in the window with the
same load and count. The tab's menu floats it again, and Page PiP's Close closes the tab.
"""

import os

PAGE = "webkit-page-picture.html"
MARKER = "ARX_WEBKIT_PAGE_PICTURE_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_PAGE_PICTURE_SMOKE opened in WebKit",
    "ARX_WEBKIT_PAGE_PICTURE_SMOKE floated",
    "ARX_WEBKIT_PAGE_PICTURE_SMOKE floating page works",
    "ARX_WEBKIT_PAGE_PICTURE_SMOKE returned",
    "ARX_WEBKIT_PAGE_PICTURE_SMOKE closed",
)

# The title the app waits for, `WebKitPagePictureSmoke.title`.
DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit Page PiP</title>"
    "<style>body{font:24px system-ui;padding:32px}</style>"
    "<h1>WebKit Page PiP</h1>"
    "<button id=\"count\">Count <span id=\"value\">0</span></button>"
    "<script>"
    "window.arxLoad = String(Math.random());"
    "window.arxCount = 0;"
    "document.getElementById('count').addEventListener('click', () => {"
    " window.arxCount += 1;"
    " document.getElementById('value').textContent = String(window.arxCount);"
    "});"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_PAGE_PICTURE_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit Page PiP smoke did not complete: " + marker)
