"""Keep a page's frame while its window is on another OS workspace (OS workspace flash).

macOS marks a window on an OS workspace that isn't active as not visible. A second later
Chromium marks its pages occluded, and `RenderWidgetHostViewMac::WasOccluded` hides the
renderer and tells `BrowserCompositorMac` the host is hidden. An Arx page has no parent
ui::Layer, so its compositor is its own (`HasOwnCompositor`), and hiding destroys it with
its CAContext. Back on that OS workspace the window shows at once, but the page view's
layer still names the destroyed context: the page shows its background until a new
compositor draws its first frame, and longer if the renderer's frame was evicted meanwhile.

Upstream keeps the frame for exactly this case, "the window is only occluded (ex: on
another space)", but only under a parent layer, which Chrome's views-hosted pages have and
Arx's don't. This extends it to a page with its own compositor: while the view is still
visible (`root_layer_->visible()`; `Hide()` clears it first), hiding keeps the compositor,
its CAContext and the frame. The renderer is hidden as before, so timers, freezing and the
page's visibility don't change; a hidden renderer submits no frames, so the compositor
idles. It isn't suspended: a lock would delay the first frame after a resize.

The kept compositor goes when the page can't come back on screen without a new one:
- `Hide()`: hidden while occluded, as a tab switch or a page leaving its window;
  `WasOccluded` returns early for a host that is already hidden, so `Hide()` drops it
  itself;
- a parent layer: any state change away from `HasOwnCompositor` clears the mark;
- memory pressure, moderate or critical: every kept compositor is dropped;
- the view's destruction (a closed tab or window, a discarded or unloaded page, a released
  profile) and shutdown, which tear the compositor down as before.

`ARX_OCCLUSION_LOG=1` logs each step with the compositor's CAContext ID and whether the
frame host still holds a frame, so a run can confirm the behaviour across one switch.

Cost: one compositor with window-sized surfaces, about 25 to 50 MB at 2x, for each page
that was showing in an occluded window (covered, minimized or on another OS workspace), as
Chrome's own pages already pay. Pages in hidden tabs are unaffected.

Anchors are upstream text only. If one changes, the build stops.
"""
from .overlay import replace_once

HEADER = "content/browser/renderer_host/browser_compositor_view_mac.h"
SOURCE = "content/browser/renderer_host/browser_compositor_view_mac.mm"
VIEW = "content/browser/renderer_host/render_widget_host_view_mac.mm"

# The retired kFrameEvictionManager tag. Freeing kept frames is what that listener did, and
# a new tag would change a base header nearly every target includes.
PRESSURE_TAG = 7


def patches():
    yield HEADER, """  // Specify if the ui::Layer should be visible or not.
  void SetViewVisible(bool visible);
""", """  // Specify if the ui::Layer should be visible or not.
  void SetViewVisible(bool visible);

  // Arx (OS workspace flash): while only occluded, as on another OS workspace,
  // a page with its own compositor keeps it and its frame. Drops what was kept;
  // Hide() and memory pressure call it.
  void ArxDropOccludedCompositor();
  bool ArxKeepsOccludedCompositor() const { return arx_kept_for_occlusion_; }
"""
    yield HEADER, "  bool render_widget_host_is_hidden_ = true;\n", """  bool render_widget_host_is_hidden_ = true;
  // Arx: the compositor stays while the host is hidden because it's only
  // occluded. Cleared by any state change away from HasOwnCompositor.
  bool arx_kept_for_occlusion_ = false;
  void ArxLogOcclusion(const char* step) const;
"""

    yield SOURCE, '#include "base/no_destructor.h"\n', """#include "base/no_destructor.h"

// Arx (OS workspace flash): the kept compositor's logging and memory pressure.
#include <cstdlib>
#include <vector>

#include "base/logging.h"
#include "base/memory/memory_pressure_listener.h"
"""
    yield SOURCE, """std::set<BrowserCompositorMac*>& GetBrowserCompositors() {
  static base::NoDestructor<std::set<BrowserCompositorMac*>> instance;
  return *instance.get();
}
""", f"""std::set<BrowserCompositorMac*>& GetBrowserCompositors() {{
  static base::NoDestructor<std::set<BrowserCompositorMac*>> instance;
  return *instance.get();
}}

// Arx: ARX_OCCLUSION_LOG=1 logs each page compositor's occlusion steps.
bool ArxOcclusionLogging() {{
  static const bool enabled = [] {{
    const char* value = std::getenv("ARX_OCCLUSION_LOG");
    return value && value[0] == '1' && value[1] == '\\0';
  }}();
  return enabled;
}}

// Arx: drops every compositor kept for occlusion under memory pressure.
class ArxOccludedCompositorPressure : public base::MemoryPressureListener {{
 public:
  ArxOccludedCompositorPressure() : registration_(kTag, this) {{}}

  void OnMemoryPressure(base::MemoryPressureLevel level) override {{
    if (level == base::MEMORY_PRESSURE_LEVEL_NONE) {{
      return;
    }}
    std::vector<BrowserCompositorMac*> kept;
    for (BrowserCompositorMac* compositor : GetBrowserCompositors()) {{
      if (compositor->ArxKeepsOccludedCompositor()) {{
        kept.push_back(compositor);
      }}
    }}
    for (BrowserCompositorMac* compositor : kept) {{
      if (GetBrowserCompositors().contains(compositor)) {{
        compositor->ArxDropOccludedCompositor();
      }}
    }}
  }}

 private:
  // The retired kFrameEvictionManager tag: a new one would change a base
  // header nearly every target includes.
  static constexpr base::MemoryPressureListenerTag kTag =
      static_cast<base::MemoryPressureListenerTag>({PRESSURE_TAG});
  base::MemoryPressureListenerRegistration registration_;
}};

void ArxWatchMemoryPressure() {{
  static base::NoDestructor<ArxOccludedCompositorPressure> pressure;
}}
"""
    yield SOURCE, """void BrowserCompositorMac::SetRenderWidgetHostIsHidden(bool hidden) {
  render_widget_host_is_hidden_ = hidden;
  UpdateState();
""", """void BrowserCompositorMac::SetRenderWidgetHostIsHidden(bool hidden) {
  render_widget_host_is_hidden_ = hidden;
  // Arx (OS workspace flash): a page whose view is still visible is only
  // occluded, as when its window is on another OS workspace. Keep its own
  // compositor, CAContext and frame, as upstream does under a parent layer
  // below, so the page shows at once when its window is back instead of its
  // background until a new compositor draws. The renderer is hidden all the
  // same. Hide(), a parent layer, memory pressure and destruction drop it.
  if (hidden && state_ == HasOwnCompositor && !parent_ui_layer_ &&
      root_layer_->visible()) {
    arx_kept_for_occlusion_ = true;
    ArxWatchMemoryPressure();
    ArxLogOcclusion("occluded-kept");
    return;
  }
  if (!hidden && arx_kept_for_occlusion_) {
    arx_kept_for_occlusion_ = false;
    // Still HasOwnCompositor, so this is a no-op, and the frame host, which
    // never saw WasHidden, is shown as the parent layer case shows it.
    UpdateState();
    delegated_frame_host_->WasShown(GetRendererLocalSurfaceId(), dfh_size_dip_,
                                    {} /* record_tab_switch_time_request */);
    ArxLogOcclusion("shown-kept");
    return;
  }
  UpdateState();
  ArxLogOcclusion(hidden ? "hidden" : "shown");
"""
    yield SOURCE, """void BrowserCompositorMac::SetViewVisible(bool visible) {
  root_layer_->SetVisible(visible);
}
""", """void BrowserCompositorMac::SetViewVisible(bool visible) {
  root_layer_->SetVisible(visible);
}

void BrowserCompositorMac::ArxDropOccludedCompositor() {
  if (!arx_kept_for_occlusion_) {
    return;
  }
  arx_kept_for_occlusion_ = false;
  // The host is hidden: this destroys the compositor and lets the frame be
  // evicted, as an ordinary hide does.
  UpdateState();
  ArxLogOcclusion("dropped");
}

void BrowserCompositorMac::ArxLogOcclusion(const char* step) const {
  if (!ArxOcclusionLogging()) {
    return;
  }
  const gfx::CALayerParams* params = GetLastCALayerParams();
  LOG(WARNING) << "ARX_OCCLUSION " << step << " compositor=" << this
               << " state=" << state_ << " context="
               << (params ? params->ca_context_id : 0)
               << " saved_frame=" << delegated_frame_host_->HasSavedFrame();
}
"""
    yield SOURCE, """  // The compositor is now detached. If this is the target state, we're done.
  state_ = HasNoCompositor;
""", """  // The compositor is now detached. If this is the target state, we're done.
  state_ = HasNoCompositor;
  // Arx: nothing is kept for occlusion without its own compositor.
  arx_kept_for_occlusion_ = false;
"""

    yield VIEW, """  browser_compositor_->SetViewVisible(is_visible_);
  WasOccluded();
""", """  browser_compositor_->SetViewVisible(is_visible_);
  WasOccluded();
  // Arx (OS workspace flash): WasOccluded returns early for a host that is
  // already hidden, so a page hidden while occluded drops what it kept here.
  browser_compositor_->ArxDropOccludedCompositor();
"""


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
