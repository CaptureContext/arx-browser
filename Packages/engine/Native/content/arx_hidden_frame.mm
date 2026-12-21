// Copied by Scripts/engine/hidden_frame_overlay.py to
// content/browser/renderer_host/arx_hidden_frame.mm.

#include "content/public/browser/arx_hidden_frame.h"

#include "content/browser/renderer_host/render_widget_host_view_base.h"
#include "content/browser/renderer_host/render_widget_host_view_mac.h"
#include "content/public/browser/web_contents.h"

namespace content {
namespace {

// The page's own view; never a child frame's, which only a frame inside
// another page has.
RenderWidgetHostViewMac* ViewOf(WebContents* contents) {
  if (!contents || contents->IsBeingDestroyed()) {
    return nullptr;
  }
  auto* view = static_cast<RenderWidgetHostViewBase*>(
      contents->GetRenderWidgetHostView());
  if (!view || view->IsRenderWidgetHostViewChildFrame()) {
    return nullptr;
  }
  return static_cast<RenderWidgetHostViewMac*>(view);
}

}  // namespace

void ArxSetKeepsHiddenFrame(WebContents* contents, bool keeps) {
  if (RenderWidgetHostViewMac* view = ViewOf(contents)) {
    view->ArxSetKeepsHiddenFrame(keeps);
  }
}

bool ArxHoldsHiddenFrame(WebContents* contents) {
  RenderWidgetHostViewMac* view = ViewOf(contents);
  return view && view->ArxHoldsHiddenFrame();
}

}  // namespace content
