"""HTTP sign-in in Arx's own sheet (#8), as an overnight app-smoke phase.

Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke` to run it. The Swift `HttpAuthSmoke` in
AppFeature (started by `ARX_HTTP_AUTH_SMOKE`) opens `/http-auth/basic` on the runner's loopback
server, which answers `401` with `WWW-Authenticate: Basic realm="Arx smoke"` until a request
carries the fixture's user and password. The phase checks that the prompt reaches Arx's sheet
on the page's window (not Chromium's dialog), that a wrong password brings the sheet back,
that the right one loads the protected page, and that Cancel on `/http-auth/cancel` shows the
server's own 401 page.

It needs a built engine with ABI63 (`http_auth_prompt_overlay.py`) and the screen, so it runs
in the coordinator's unattended round, never during the day.
"""

import base64
import os

ENVIRONMENT = "ARX_HTTP_AUTH_SMOKE"
STAGES = (
    "ARX_HTTP_AUTH_SMOKE sheet shown",
    "ARX_HTTP_AUTH_SMOKE wrong password asked again",
    "ARX_HTTP_AUTH_SMOKE signed in",
    "ARX_HTTP_AUTH_SMOKE cancel showed the server's page",
)
MARKER = "ARX_HTTP_AUTH_SMOKE_SUCCESS"

PATH = "/http-auth/basic"
REALM = "Arx smoke"

# Never signs in, in a realm of its own: after the phase signed in to `PATH`, Chromium sends the
# cached credentials here first, and the 401 still brings up a fresh prompt to cancel.
CANCEL_PATH = "/http-auth/cancel"
CANCEL_REALM = "Arx smoke cancel"
USERNAME = "arx"
PASSWORD = "kumquat"

SIGNED_IN = b'<!doctype html><meta charset="utf-8"><title>Arx HTTP auth signed in</title><p>Signed in.</p>'
REFUSED = b'<!doctype html><meta charset="utf-8"><title>Arx HTTP auth refused</title><p>401: not signed in.</p>'


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    """Nothing to write: the server answers the path itself. Returns the phase's variable."""
    return {ENVIRONMENT: "1"}


def expected_authorization():
    token = base64.b64encode(f"{USERNAME}:{PASSWORD}".encode()).decode()
    return f"Basic {token}"


def serve(handler):
    """Answers the phase's path on `handler`; False for any other path."""
    path = handler.path.split("?", 1)[0]
    if path not in (PATH, CANCEL_PATH):
        return False
    if path == PATH and handler.headers.get("Authorization") == expected_authorization():
        status, body = 200, SIGNED_IN
    else:
        status, body = 401, REFUSED
    realm = REALM if path == PATH else CANCEL_REALM
    handler.send_response(status)
    if status == 401:
        handler.send_header("WWW-Authenticate", f'Basic realm="{realm}", charset="UTF-8"')
    handler.send_header("Content-Type", "text/html; charset=utf-8")
    handler.send_header("Content-Length", str(len(body)))
    handler.send_header("Cache-Control", "no-store")
    handler.end_headers()
    handler.wfile.write(body)
    return True


def verify(stdout: str):
    """The phase printed each stage, in order, and its success line."""
    lines = stdout.splitlines()
    position = -1
    for line in STAGES + (MARKER,):
        try:
            position = lines.index(line, position + 1)
        except ValueError:
            raise ValueError(f"HTTP sign-in phase did not complete: {line}") from None
