"""Reader and Dark pages on a WebKit page (DEV-1369).

The app smoke's overnight `webkit-reading` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitReadingSmoke`) lists `localhost` for WebKit and opens `webkit-reading.html` there.
The page's article check finds the article, Reader's own key opens it and closes it again. Dark
pages set to Always darken the page with Arx's stylesheet; the Dark Page command turns the site
off, which restores the page without a reload (the page counts its loads), and on again. It ends
by opening the page's unlisted `127.0.0.1` address, which moves the tab back to Chromium.
"""

import os

PAGE = "webkit-reading.html"
MARKER = "ARX_WEBKIT_READING_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_READING_SMOKE in WebKit",
    "ARX_WEBKIT_READING_SMOKE read",
    "ARX_WEBKIT_READING_SMOKE darkened",
    "ARX_WEBKIT_READING_SMOKE restored without a reload",
)

PARAGRAPH = (
    "The lighthouse keeper climbed the spiral stairs every evening, counting the steps as his father "
    "had, and wound the clockwork that turned the great lens. Ships far out at sea saw the beam sweep "
    "across the water and knew the rocks were near, and the keeper wrote each night in his log."
)

DOCUMENT = (
    "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><title>The keeper</title>"
    "<style>body{font:18px Georgia;padding:48px;background:#fff;color:#222}</style>"
    "<nav><a href=\"/\">Home</a> <a href=\"/news\">News</a></nav>"
    "<article><h1>The keeper</h1>"
    + "".join("<p>" + PARAGRAPH + "</p>" for _ in range(8))
    + "</article><footer>Footer links</footer>"
    "<script>window.loads = (window.loads || 0) + 1;</script></html>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_READING_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit reading smoke did not complete: " + marker)
