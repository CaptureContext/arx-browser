"""`window.prompt` on a WebKit page shows a sheet with a text field (DEV-1363).

The app smoke's overnight `webkit-prompt` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke`
to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitPromptSmoke`) lists `localhost` for WebKit and opens `webkit-prompt.html` there.
The page asks `prompt('Your name?', 'Ann')`: the sheet shows the message and a field holding
"Ann"; "Bob" and OK answer "Bob", and asked again, Cancel answers `null`. The phase then opens the
page's unlisted `127.0.0.1` address, which moves the tab back to Chromium.
"""

import os

PAGE = "webkit-prompt.html"
MARKER = "ARX_WEBKIT_PROMPT_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_PROMPT_SMOKE in WebKit",
    "ARX_WEBKIT_PROMPT_SMOKE answered",
    "ARX_WEBKIT_PROMPT_SMOKE cancelled",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit prompt</title>"
    "<style>body{font:24px system-ui;padding:48px}</style>"
    "<h1>WebKit prompt</h1>"
    "<script>"
    # A timer, so the phase's own script returns while the sheet waits for an answer.
    "window.askName = () => setTimeout(() => {"
    " document.title = 'answer:' + prompt('Your name?', 'Ann'); }, 0);"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_PROMPT_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit prompt smoke did not complete: " + marker)
