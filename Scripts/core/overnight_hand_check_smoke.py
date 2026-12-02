"""The hand checks owed on the changes merged on 24 Nov 2026, as overnight app-smoke phases.

Set `ARX_SMOKE_OVERNIGHT=1` for `make app-smoke` to run them: they click, type and drag in Arx's
windows, so they need the screen and nobody at the Mac. Each phase is a Swift `…Smoke` in
AppFeature, started by its own environment variable after the WebKit phases, on fixture pages this
module writes into the runner's loopback root:

- `undo-key` (the ⌘Z ticket, DEV-1341, `UndoKeySmoke`): in a contenteditable whose keydown
  handler takes ⌘Z, the page's handler gets the key while text is being edited and no native undo
  runs; in a textarea with no handler, ⌘Z undoes the typing natively.
- `command-bar-fill` (the → fill ticket, DEV-1343, `CommandBarFillSmoke`): with a page result
  highlighted, → at the end of the typed text fills the field with its address; → in the middle
  of the text only moves the caret.
- `sidebar-reveal` (the sidebar changes of 24 Nov, reported on the overnight ticket DEV-1355,
  `SidebarRevealSmoke`): Duplicate keeps the selection; ⌘9 and Select Tab scroll a tab out of view
  into view; scrolled past the selected tab, the list shows Show Selected Tab at that edge, and
  clicking it scrolls back.
- `page-picture-close` (the Page PiP Close ticket, DEV-1345, `PagePictureCloseSmoke`): Page PiP's
  Close sends an ordinary tab to the Tab Archive, leaves a pinned tab in place unloaded, and asks a
  page whose before-unload cancels, where Cancel keeps both the tab and Page PiP.
- `launcher-drag` (the launcher drag ticket, DEV-1348, `LauncherDragSmoke`): the Little Arx
  launcher moves when dragged from a result row, the field's padding and the bar's bottom edge,
  stays open with the keyboard, and a click on a result still opens it.
- `space-transition` (the space transitions ticket, DEV-1433, `SpaceTransitionSmoke`): Instant
  draws nothing; Scroll, Lightweight and Magnetic each move the page area with the sidebar for
  ⌥⌘→, the switcher's slide and a trackpad swipe, a Peek over its tab moves with it, and a swipe
  that turns back lands where it began.
"""

import os
from pathlib import Path

# One entry per phase: the variable that starts it, its stage lines in order and its success line.
PHASES = {
    "undo-key": {
        "environment": "ARX_UNDO_KEY_SMOKE",
        "stages": (
            "ARX_UNDO_KEY_SMOKE editor focused",
            "ARX_UNDO_KEY_SMOKE editor handled",
            "ARX_UNDO_KEY_SMOKE field undone natively",
        ),
        "marker": "ARX_UNDO_KEY_SMOKE_SUCCESS",
    },
    "command-bar-fill": {
        "environment": "ARX_COMMAND_BAR_FILL_SMOKE",
        "stages": (
            "ARX_COMMAND_BAR_FILL_SMOKE page result highlighted",
            "ARX_COMMAND_BAR_FILL_SMOKE filled",
            "ARX_COMMAND_BAR_FILL_SMOKE mid-text caret moved",
        ),
        "marker": "ARX_COMMAND_BAR_FILL_SMOKE_SUCCESS",
    },
    "sidebar-reveal": {
        "environment": "ARX_SIDEBAR_REVEAL_SMOKE",
        "stages": (
            "ARX_SIDEBAR_REVEAL_SMOKE duplicates kept the selection",
            "ARX_SIDEBAR_REVEAL_SMOKE last tab revealed",
            "ARX_SIDEBAR_REVEAL_SMOKE selected tab revealed",
            "ARX_SIDEBAR_REVEAL_SMOKE button above scrolled back",
            "ARX_SIDEBAR_REVEAL_SMOKE button below scrolled back",
        ),
        "marker": "ARX_SIDEBAR_REVEAL_SMOKE_SUCCESS",
    },
    "page-picture-close": {
        "environment": "ARX_PAGE_PICTURE_CLOSE_SMOKE",
        "stages": (
            "ARX_PAGE_PICTURE_CLOSE_SMOKE ordinary tab archived",
            "ARX_PAGE_PICTURE_CLOSE_SMOKE pinned tab kept unloaded",
            "ARX_PAGE_PICTURE_CLOSE_SMOKE asked and cancel kept both",
            "ARX_PAGE_PICTURE_CLOSE_SMOKE leave closed both",
        ),
        "marker": "ARX_PAGE_PICTURE_CLOSE_SMOKE_SUCCESS",
    },
    "space-transition": {
        "environment": "ARX_SPACE_TRANSITION_SMOKE",
        "stages": (
            "ARX_SPACE_TRANSITION_SMOKE instant drew nothing",
            "ARX_SPACE_TRANSITION_SMOKE scroll key slid with the Peek",
            "ARX_SPACE_TRANSITION_SMOKE scroll switcher slid back",
            "ARX_SPACE_TRANSITION_SMOKE scroll swipe followed and reversed",
            "ARX_SPACE_TRANSITION_SMOKE lightweight key slid with the Peek",
            "ARX_SPACE_TRANSITION_SMOKE lightweight switcher slid back",
            "ARX_SPACE_TRANSITION_SMOKE lightweight swipe followed and reversed",
            "ARX_SPACE_TRANSITION_SMOKE magnetic key slid with the Peek",
            "ARX_SPACE_TRANSITION_SMOKE magnetic switcher slid back",
            "ARX_SPACE_TRANSITION_SMOKE magnetic swipe followed and reversed",
        ),
        "marker": "ARX_SPACE_TRANSITION_SMOKE_SUCCESS",
    },
    "launcher-drag": {
        "environment": "ARX_LAUNCHER_DRAG_SMOKE",
        "stages": (
            "ARX_LAUNCHER_DRAG_SMOKE results shown",
            "ARX_LAUNCHER_DRAG_SMOKE dragged by a result row",
            "ARX_LAUNCHER_DRAG_SMOKE dragged by the field's padding",
            "ARX_LAUNCHER_DRAG_SMOKE dragged by the bottom edge",
            "ARX_LAUNCHER_DRAG_SMOKE click opened the result",
        ),
        "marker": "ARX_LAUNCHER_DRAG_SMOKE_SUCCESS",
    },
}

# DEV-1341: the page focuses the phase's own element as it loads. The editor's keydown handler
# takes ⌘Z; both count native undos through `beforeinput`.
UNDO_KEY = """<!doctype html><meta charset="utf-8"><title>Arx Undo Key loading</title>
<style>body{margin:0;font:24px system-ui}
#editor,#field{display:block;box-sizing:border-box;width:100%;height:45vh;margin:0;padding:16px;
border:1px solid #888;font:24px system-ui}</style>
<div id="editor" contenteditable="true"></div><textarea id="field"></textarea>
<script>
const phase = new URLSearchParams(location.search).get('phase');
const element = document.getElementById(phase === 'editor' ? 'editor' : 'field');
let undo = 0, native = 0;
const text = () => phase === 'editor' ? element.textContent : element.value;
const show = () => {
  document.title = 'Arx Undo Key ' + phase + ':text=' + text() + ':undo=' + undo + ':native=' + native;
};
if (phase === 'editor') {
  element.addEventListener('keydown', event => {
    if (event.metaKey && !event.shiftKey && event.key === 'z') { event.preventDefault(); undo += 1; show(); }
  });
}
element.addEventListener('beforeinput', event => { if (event.inputType === 'historyUndo') native += 1; });
element.addEventListener('input', show);
element.focus();
requestAnimationFrame(() => requestAnimationFrame(show));
</script>
"""

# DEV-1343: a page the command bar finds by its title's last word, in history and open tabs.
COMMAND_BAR_FILL = """<!doctype html><meta charset="utf-8"><title>Arx command fill kumquat</title>
<p>The page the command bar's → fills in.</p>
"""

# The sidebar phase duplicates this tab until the list scrolls.
SIDEBAR_REVEAL = """<!doctype html><meta charset="utf-8"><title>Arx sidebar reveal</title>
<p>The tab the sidebar phase copies.</p>
"""

# DEV-1345: `?kind=plain|pinned|asks`. The asking page's before-unload cancels while its text area,
# which fills the page, holds text.
PAGE_PICTURE_CLOSE = """<!doctype html><meta charset="utf-8"><title>Arx PiP close loading</title>
<style>html,body{margin:0;height:100%}
textarea{width:100%;height:100%;box-sizing:border-box;font:24px system-ui}</style>
<textarea id="area"></textarea>
<script>
const kind = new URLSearchParams(location.search).get('kind');
const area = document.getElementById('area');
document.title = 'Arx PiP close ' + kind;
area.addEventListener('input', () => { document.title = 'Arx PiP close ' + kind + ' typed'; });
if (kind === 'asks') {
  addEventListener('beforeunload', event => {
    if (area.value) { event.preventDefault(); event.returnValue = ''; }
  });
}
</script>
"""

# DEV-1348: the page a click on the launcher's first result opens.
LAUNCHER_DRAG = """<!doctype html><meta charset="utf-8"><title>Arx launcher drag</title>
<p>The page the launcher's result opens.</p>
"""

# DEV-1433: `?space=first|second|peek`, each a page of its own colour with its name across it,
# so a recording of the transition shows which page area is which.
SPACE_TRANSITION = """<!doctype html><meta charset="utf-8"><title>Arx space transition loading</title>
<style>html,body{margin:0;height:100%}body{display:grid;place-items:center;font:64px system-ui;color:#fff}</style>
<body><script>
const space = new URLSearchParams(location.search).get('space');
document.body.style.background = {first: '#2b6cb0', second: '#c05621', peek: '#2f855a'}[space] || '#555';
document.body.textContent = space;
document.title = 'Arx space transition ' + space;
</script>
"""

PAGES = {
    "undo-key.html": UNDO_KEY,
    "command-fill.html": COMMAND_BAR_FILL,
    "sidebar-reveal.html": SIDEBAR_REVEAL,
    "page-picture-close.html": PAGE_PICTURE_CLOSE,
    "launcher-drag.html": LAUNCHER_DRAG,
    "space-transition.html": SPACE_TRANSITION,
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
                raise ValueError(f"Overnight hand-check phase {name} did not complete: {line}") from None
