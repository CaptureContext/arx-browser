"""A WebKit page's downloads in Arx's Downloads list (DEV-1357).

The app smoke's overnight `webkit-download` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitDownloadSmoke`) lists `localhost` for WebKit and opens `webkit-download.html` there,
so the tab moves to WebKit. From that page it downloads the download smoke's fixture endpoints by
script: `/downloads/complete` finishes in the profile's download folder (the download smoke's
folder) with the fixture's bytes and shows in the app's Downloads list as a WebKit transfer from
the tab; `/downloads/resumable` pauses and resumes to its last byte; `/downloads/slow` is
cancelled. Every WebKit transfer then leaves the list and the tab returns to Chromium. It runs
after the download smoke, which expects the list to hold only its own transfers.
"""

import os

PAGE = "webkit-download.html"
MARKER = "ARX_WEBKIT_DOWNLOAD_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_DOWNLOAD_SMOKE in WebKit",
    "ARX_WEBKIT_DOWNLOAD_SMOKE listed",
    "ARX_WEBKIT_DOWNLOAD_SMOKE paused",
    "ARX_WEBKIT_DOWNLOAD_SMOKE resumed",
    "ARX_WEBKIT_DOWNLOAD_SMOKE cancelled",
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(
            "<!doctype html><meta charset=\"utf-8\"><title>WebKit download</title>"
            "<style>body{font:32px system-ui;padding:64px}</style>"
            "<h1>WebKit download</h1><p>Owned WebKit download document.</p>"
        )
    return {"ARX_WEBKIT_DOWNLOAD_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit download smoke did not complete: " + marker)
