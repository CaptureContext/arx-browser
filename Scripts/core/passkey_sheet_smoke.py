"""The passkey sheet over Little Arx (#9), as an overnight app-smoke phase.

Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke` to run it. The Swift `PasskeySheetSmoke` in
AppFeature (started by `ARX_PASSKEY_SHEET_SMOKE`) opens `passkey-sheet.html` on `localhost` in a
new Little Arx. Once the page has focus it calls `navigator.credentials.get` for one made-up
credential over the hybrid transport (a phone, by QR code), and Chromium shows its passkey sheet.
The phase checks that the sheet is a child window of the Little Arx panel, at its level and in
front of it, at the top of the page, and that it moves with the panel. With the HTTP sign-in
phase on (#8), it also checks that the sign-in sheet attaches to the panel. Closing the Little
Arx ends the request; no authenticator answers and no account is used.

It needs a built engine with #9's change to `page_consent_host.mm` and the screen, so it runs in
the coordinator's unattended round, never during the day.
"""

import os
from pathlib import Path

from . import http_auth_smoke

ENVIRONMENT = "ARX_PASSKEY_SHEET_SMOKE"
PAGE = "passkey-sheet.html"
MARKER = "ARX_PASSKEY_SHEET_SMOKE_SUCCESS"

# The relying party is `localhost`: WebAuthn refuses an IP address. The request waits for focus,
# since Chromium refuses one from a page without it, and reports itself in the title.
DOCUMENT = """<!doctype html><meta charset="utf-8"><title>Arx passkey ready</title>
<style>body{font:20px system-ui;margin:24px}</style>
<p>Passkey sheet over Little Arx</p>
<script>
let asked = false;
function ask() {
  if (asked || !document.hasFocus()) return;
  asked = true;
  document.title = "Arx passkey pending";
  navigator.credentials.get({publicKey: {
    challenge: crypto.getRandomValues(new Uint8Array(32)),
    rpId: "localhost",
    allowCredentials: [{type: "public-key", id: new Uint8Array(16).fill(7), transports: ["hybrid"]}],
    userVerification: "discouraged",
    timeout: 120000,
  }}).then(
    () => { document.title = "Arx passkey answered"; },
    (error) => { document.title = "Arx passkey error " + error.name; },
  );
}
window.addEventListener("focus", ask);
setInterval(ask, 100);
</script>
"""


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root: Path):
    """Writes the fixture page; returns the phase's variable."""
    with (root / PAGE).open("x", encoding="utf-8") as page:
        page.write(DOCUMENT)
    return {ENVIRONMENT: "1"}


def stages(environment=os.environ):
    lines = [
        "ARX_PASSKEY_SHEET_SMOKE request pending",
        "ARX_PASSKEY_SHEET_SMOKE sheet is a child of the panel, in front of it",
        "ARX_PASSKEY_SHEET_SMOKE sheet at the top of the page",
        "ARX_PASSKEY_SHEET_SMOKE sheet moves with the panel",
    ]
    if http_auth_smoke.enabled(environment):
        lines.append("ARX_PASSKEY_SHEET_SMOKE sign-in sheet attached to Little Arx")
    return tuple(lines)


def verify(stdout: str, environment=os.environ):
    """The phase printed each stage, in order, and its success line."""
    lines = stdout.splitlines()
    position = -1
    for line in stages(environment) + (MARKER,):
        try:
            position = lines.index(line, position + 1)
        except ValueError:
            raise ValueError(f"Passkey sheet phase did not complete: {line}") from None
