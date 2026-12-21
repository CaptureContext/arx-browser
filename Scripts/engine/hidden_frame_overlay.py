"""Let the app keep a hidden page's last frame (DEV-1539, Settings › Advanced › Memory).

A page whose view leaves its window is hidden: `RenderWidgetHostViewMac::Hide` destroys its own
compositor with its CAContext and lets its frame be evicted, so the page shows nothing when it's
back until a new compositor draws. The No optimization and Soft memory levels keep the pages
likely to be shown next drawn instead. `occluded_frame_overlay.py` already keeps the compositor of
a page that is only occluded, whose root layer stays visible; for a page the app marks, `Hide`
leaves the root layer visible and drops nothing, so the same path keeps it.

The renderer is hidden as before, so a kept page's timers and visibility don't change. Memory
pressure, the view's destruction and `ArxSetKeepsHiddenFrame(false)` drop what was kept. Cost: as
the occluded overlay's, about 25 to 50 MB at 2x for each page kept.

`content::ArxSetKeepsHiddenFrame` and `ArxHoldsHiddenFrame` (Native/content/arx_hidden_frame.*)
reach the view; `page_keep_bridge.mm` calls them. Runs after occluded_frame_overlay, whose methods
it calls, and anchors only on upstream text that overlay leaves alone.
"""

import shutil

HEADER = "content/browser/renderer_host/render_widget_host_view_mac.h"
VIEW = "content/browser/renderer_host/render_widget_host_view_mac.mm"


def patches():
    """(relative path, upstream anchor, replacement) for each edit."""
    yield ("content/public/browser/BUILD.gn", '    "authenticator_common.h",',
           '    "arx_hidden_frame.h",\n    "authenticator_common.h",')
    yield ("content/browser/BUILD.gn", '      "renderer_host/browser_compositor_view_mac.mm",',
           '      "renderer_host/arx_hidden_frame.mm",\n'
           '      "renderer_host/browser_compositor_view_mac.mm",')
    yield (HEADER, "  void Hide() override;\n", """  void Hide() override;

  // Arx (DEV-1539): while kept, Hide() keeps the page's own compositor and last
  // frame, as an occluded window's page does (content/public/browser/
  // arx_hidden_frame.h).
  void ArxSetKeepsHiddenFrame(bool keeps);
  bool ArxHoldsHiddenFrame() const;
""")
    yield (HEADER, "  bool is_visible_ = false;\n", """  bool is_visible_ = false;
  // Arx (DEV-1539): set by ArxSetKeepsHiddenFrame.
  bool arx_keeps_hidden_frame_ = false;
""")
    yield (VIEW, """void RenderWidgetHostViewMac::Hide() {
  is_visible_ = false;
""", """void RenderWidgetHostViewMac::ArxSetKeepsHiddenFrame(bool keeps) {
  if (arx_keeps_hidden_frame_ == keeps) {
    return;
  }
  arx_keeps_hidden_frame_ = keeps;
  // A page kept while hidden drops its frame as Hide() would have.
  if (!keeps && !is_visible_) {
    browser_compositor_->SetViewVisible(false);
    browser_compositor_->ArxDropOccludedCompositor();
  }
}

bool RenderWidgetHostViewMac::ArxHoldsHiddenFrame() const {
  return !is_visible_ && browser_compositor_->ArxKeepsOccludedCompositor();
}

void RenderWidgetHostViewMac::Hide() {
  // Arx (DEV-1539): the root layer stays visible, so WasOccluded keeps the
  // compositor and its frame as it does for an occluded window's page. A page
  // hidden while occluded already keeps them.
  if (arx_keeps_hidden_frame_) {
    is_visible_ = false;
    ns_view_->SetVisible(is_visible_);
    WasOccluded();
    return;
  }

  is_visible_ = false;
""")


def apply(source):
    from .config import PACKAGE
    from .overlay import replace_once

    for name, folder in (("arx_hidden_frame.h", "content/public/browser"),
                         ("arx_hidden_frame.mm", "content/browser/renderer_host")):
        destination = source / folder / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(PACKAGE / "Native/content" / name, destination)
    for relative, old, new in patches():
        replace_once(source / relative, old, new)
