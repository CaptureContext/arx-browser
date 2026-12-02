"""The PiP phases of the overnight run of 2 Dec 2026, as overnight app-smoke phases.

Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke` to run them: they click Media PiP's window
through the window server and move Page PiP's window, so they need the screen and nobody at the
Mac.

- `media-pip-double-click` (the media PiP double-click issue, #6): inside the media smoke's
  automatic PiP step (`AutomaticPictureInPictureSmoke`), while the video floats and another tab
  shows, a single click on the video keeps it floating, and a double-click closes PiP and shows
  the video's tab again, as Back to Tab does. Needs an engine with #6's motion change.
- `page-picture-top-edge` (the PagePiP top-edge gap issue, #7, `PagePictureTopEdgeSmoke`): pinned
  to the top right corner, the page rises to the top edge as the header hides, keeping its size,
  and goes back down as it shows; at the bottom right corner it stays.
"""

import os
from pathlib import Path

# One entry per phase: the variable that starts it, its stage lines in order and its success line.
PHASES = {
    "media-pip-double-click": {
        "environment": "ARX_MEDIA_PIP_DOUBLE_CLICK_SMOKE",
        "stages": (
            "ARX_MEDIA_PIP_DOUBLE_CLICK_SMOKE single click kept PiP",
            "ARX_MEDIA_PIP_DOUBLE_CLICK_SMOKE double-click returned the video",
        ),
        "marker": "ARX_MEDIA_PIP_DOUBLE_CLICK_SMOKE_SUCCESS",
    },
    "page-picture-top-edge": {
        "environment": "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE",
        "stages": (
            "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE pinned top: page rose to the edge",
            "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE header shown: page back down",
            "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE pinned bottom: page stayed",
        ),
        "marker": "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE_SUCCESS",
    },
}

# #7: a page that fills Page PiP's window with colour, so a gap above it shows in a screenshot.
PAGE_PICTURE_TOP_EDGE = """<!doctype html><meta charset="utf-8"><title>Arx PiP top edge</title>
<style>html,body{margin:0;height:100%;background:#2b6cb0;color:#fff;font:24px system-ui}
body{display:flex;align-items:center;justify-content:center}</style>
<p>Page PiP at the top edge</p>
"""

PAGES = {
    "page-picture-top-edge.html": PAGE_PICTURE_TOP_EDGE,
}


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root: Path):
    """Writes every phase's fixture page; returns the variables that start the phases."""
    for name, document in PAGES.items():
        with (root / name).open("x", encoding="utf-8") as page:
            page.write(document)
    return {phase["environment"]: "1" for phase in PHASES.values()}


def verify(stdout: str):
    """Every phase printed each of its stages, in order, and its success line."""
    lines = stdout.splitlines()
    for name, phase in PHASES.items():
        position = -1
        for line in phase["stages"] + (phase["marker"],):
            try:
                position = lines.index(line, position + 1)
            except ValueError:
                raise ValueError(f"Overnight PiP phase {name} did not complete: {line}") from None
