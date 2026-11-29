"""A WebKit page with an unsent form asks before it goes (DEV-1361).

The app smoke's overnight `webkit-unload` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it shows a page in WebKit, which starts WebKit's own processes, and clicks and types in
the window.

The app (`WebKitUnloadSmoke`) lists `localhost` for WebKit and opens `webkit-unload.html` there in
a new tab: a text area filling the page and a `beforeunload` handler that cancels while it holds
text. Closing it before anyone used it asks nothing and runs no handler. After a click and a key,
a typed address (`webkit-unload-next.html`) asks Leave site? and Cancel keeps the page; Close Tab
asks, Cancel keeps the tab, and Leave closes it.
"""

import os
from pathlib import Path

PAGE = "webkit-unload.html"
NEXT_PAGE = "webkit-unload-next.html"
MARKER = "ARX_WEBKIT_UNLOAD_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_UNLOAD_SMOKE opened in WebKit",
    "ARX_WEBKIT_UNLOAD_SMOKE unused page closes",
    "ARX_WEBKIT_UNLOAD_SMOKE typed",
    "ARX_WEBKIT_UNLOAD_SMOKE typed address kept",
    "ARX_WEBKIT_UNLOAD_SMOKE close kept",
    "ARX_WEBKIT_UNLOAD_SMOKE closed",
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root: Path):
    """`webkit-unload.html`, a text area whose page cancels before-unload while it holds text, and
    `webkit-unload-next.html`, where a typed address would go."""
    (root / PAGE).write_text(
        '<!doctype html><html><head><meta charset="utf-8"><title>Arx WebKit unload</title>'
        "<style>html,body{margin:0;height:100%}"
        "textarea{width:100%;height:100%;box-sizing:border-box;font-size:24px}</style></head>"
        '<body><textarea id="area"></textarea><script>'
        "window.unloadRuns = 0;"
        "addEventListener('beforeunload', (event) => {"
        " window.unloadRuns += 1;"
        " if (document.getElementById('area').value) { event.preventDefault(); event.returnValue = ''; }"
        "});"
        "</script></body></html>",
        encoding="utf-8",
    )
    (root / NEXT_PAGE).write_text(
        '<!doctype html><html><head><meta charset="utf-8"><title>Arx WebKit unload next</title></head>'
        "<body><p>The typed address.</p></body></html>",
        encoding="utf-8",
    )
    return {"ARX_WEBKIT_UNLOAD_SMOKE": "1"}


def verify(stdout: str):
    """Every stage, in a run that opened the page in WebKit."""
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit unload smoke did not complete: " + marker)
