"""An agent reads and acts on a WebKit page through the MCP helper (DEV-1373).

The app smoke's overnight `webkit-agents` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitAgentsSmoke`) lists `localhost` for WebKit, opens `webkit-agents.html` there and
grants a disposable MCP client that tab. Through the real helper it checks the inventory names
the tab's engine, inspects the page (its heading's text, the Count button's name, no password
field), clicks Count, replaces and types text, submits the form with Enter, scrolls, waits and
captures, then moves the tab back to Chromium with `browser_tabs` `setPageEngine`.
"""

import os

PAGE = "webkit-agents.html"
MARKER = "ARX_WEBKIT_AGENTS_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_AGENTS_SMOKE in WebKit",
    "ARX_WEBKIT_AGENTS_SMOKE inventory",
    "ARX_WEBKIT_AGENTS_SMOKE inspected",
    "ARX_WEBKIT_AGENTS_SMOKE acted",
    "ARX_WEBKIT_AGENTS_SMOKE waited and captured",
    "ARX_WEBKIT_AGENTS_SMOKE moved to Chromium",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit agents</title>"
    "<style>body{font:24px system-ui;padding:48px}main{min-height:3000px}</style>"
    "<main><h1>WebKit agents</h1>"
    "<button aria-label=\"Count\" onclick=\"document.title = 'Count ' + (++this.dataset.count)\""
    " data-count=\"0\">+1</button>"
    "<form onsubmit=\"event.preventDefault(); document.title = 'Submitted ' + this.q.value\">"
    "<input name=\"q\" aria-label=\"Query\">"
    "<input name=\"p\" type=\"password\" aria-label=\"Password\" value=\"fixture\">"
    "</form></main>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_AGENTS_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit agents smoke did not complete: " + marker)
