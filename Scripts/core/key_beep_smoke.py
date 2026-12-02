"""A typed key a page leaves unhandled doesn't end in AppKit's beep (the Netflix Space beep
issue, #5).

The app smoke's overnight `key-beep` phase. Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke` to run
it: it opens a page in WebKit, which starts WebKit's own processes.

The fixture is a player that can't scroll and toggles on Space's `keyup`, calling `preventDefault`
only there, as Netflix's does, so its `keydown` is left unhandled. The app (`KeyBeepSmoke`) opens it
on `localhost`, listed for WebKit as Netflix is, then on `127.0.0.1` in Chromium, and puts a
recorder right after the page's view in the responder chain, where AppKit would beep. Space and a
letter reach the page and not the recorder on both engines; Return, which the page leaves too,
still goes on in WebKit.
"""

import os

PAGE = "key-beep.html"
MARKER = "ARX_KEY_BEEP_SMOKE_SUCCESS"
STAGES = (
    "ARX_KEY_BEEP_SMOKE opened in WebKit",
    "ARX_KEY_BEEP_SMOKE WebKit kept Space and a letter",
    "ARX_KEY_BEEP_SMOKE WebKit passed Return on",
    "ARX_KEY_BEEP_SMOKE opened in Chromium",
    "ARX_KEY_BEEP_SMOKE Chromium kept Space and a letter",
)

# The title the app reads, `KeyBeepSmoke.title(downs:toggles:)`.
DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>Arx Key Beep:downs=0:toggles=0</title>"
    "<style>html,body{margin:0;height:100%;overflow:hidden;font:24px system-ui}"
    "#player{width:100%;height:100%;background:#123;color:#fff;outline:none}</style>"
    "<div id=\"player\" tabindex=\"0\">Player</div>"
    "<script>"
    "let downs = 0, toggles = 0;"
    "const show = () => { document.title = `Arx Key Beep:downs=${downs}:toggles=${toggles}`; };"
    "addEventListener('keydown', () => { downs += 1; show(); });"
    "addEventListener('keyup', (event) => {"
    " if (event.key === ' ') { event.preventDefault(); toggles += 1; show(); }"
    "});"
    "document.getElementById('player').focus();"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_KEY_BEEP_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("Key beep smoke did not complete: " + marker)
