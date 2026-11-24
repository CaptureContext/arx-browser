"""Find in page on a WebKit page, with the match count and the current match (DEV-1358).

The app smoke's overnight `webkit-find` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitFindSmoke`) lists `localhost` for WebKit and opens `webkit-find.html` there. The
page has "kiwi" twice in its own text, in different cases, once in an open shadow root and once
in a same-origin frame, plus a hidden one that isn't counted. Through the find bar's own actions
the phase checks 1/4, steps with ⌘G and ⇧⌘G with wrap, adds a match between steps and sees 1/5,
then a query with no match (0/0) and closing the bar. It ends by opening the page's unlisted
`127.0.0.1` address, which moves the tab back to Chromium.
"""

import os

PAGE = "webkit-find.html"
MARKER = "ARX_WEBKIT_FIND_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_FIND_SMOKE in WebKit",
    "ARX_WEBKIT_FIND_SMOKE counted",
    "ARX_WEBKIT_FIND_SMOKE stepped",
    "ARX_WEBKIT_FIND_SMOKE recounted",
    "ARX_WEBKIT_FIND_SMOKE no match and closed",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit find</title>"
    "<style>body{font:24px system-ui;padding:48px}</style>"
    "<h1>WebKit find</h1>"
    "<p>A kiwi in the page.</p>"
    "<p>Another KIWI, in capitals.</p>"
    "<p hidden>A hidden kiwi.</p>"
    "<div id=\"host\"></div>"
    "<iframe srcdoc=\"&lt;p&gt;A kiwi in a frame.&lt;/p&gt;\"></iframe>"
    "<script>"
    "document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML ="
    " '<p>A kiwi in a shadow root.</p>';"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_FIND_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit find smoke did not complete: " + marker)
