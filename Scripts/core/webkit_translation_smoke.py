"""Translate on a WebKit page (DEV-1356).

The app smoke's overnight `webkit-translate` phase. Set `ARX_SMOKE_OVERNIGHT=1` for
`make app-smoke` to run it: it shows a page in WebKit, which starts WebKit's own processes.

The app (`WebKitTranslationSmoke`) lists `localhost` for WebKit and opens `webkit-translate.html`
there in a new tab, so the page shows in WebKit. With the ARX_TRANSLATE feature flag on, as it is
by default, the URL bar offers translation from French once the page's language is read;
Translate replaces the French in the WebKit page with its link kept on the translated words, and
Show Original brings it back. The WebKit page's own menu then offers Translate Page, which
translates it again and, chosen once more, shows the original. A Mac that hasn't downloaded
French and English for Apple's translation, or a run with the flag off, skips the phase and says
so: the smoke never downloads languages.
"""

import os
from pathlib import Path

PAGE = "webkit-translate.html"
MARKER = "ARX_WEBKIT_TRANSLATE_SMOKE_SUCCESS"
SKIPPED = "ARX_WEBKIT_TRANSLATE_SMOKE_SKIPPED"
OPENED = "ARX_WEBKIT_TRANSLATE_SMOKE opened in WebKit"
STAGES = (
    "ARX_WEBKIT_TRANSLATE_SMOKE offered",
    "ARX_WEBKIT_TRANSLATE_SMOKE translated",
    "ARX_WEBKIT_TRANSLATE_SMOKE restored",
    "ARX_WEBKIT_TRANSLATE_SMOKE page menu",
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root: Path):
    """`webkit-translate.html`: French paragraphs, one with a link inside its sentence."""
    (root / PAGE).write_text(
        '<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>Arx WebKit traduction</title></head>'
        "<body><h1>Les réglages</h1>"
        '<p>Cliquez <a id="link" href="#reglages">ici</a> pour ouvrir les réglages de la page.</p>'
        "<p>Bonjour tout le monde, ceci est une page WebKit pour la traduction.</p>"
        "</body></html>",
        encoding="utf-8",
    )
    return {"ARX_WEBKIT_TRANSLATE_SMOKE": "1"}


def verify(stdout: str):
    """The page opened in WebKit, then every step or the skip on a Mac without the languages."""
    lines = stdout.splitlines()
    if OPENED not in lines and not any(line.startswith(SKIPPED) for line in lines):
        raise ValueError("WebKit translation smoke did not open the page in WebKit")
    if any(line.startswith(SKIPPED) for line in lines):
        return
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit translation smoke did not complete: " + marker)
