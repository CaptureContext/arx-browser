// Copied by Scripts/engine/hidden_frame_overlay.py to
// content/public/browser/arx_hidden_frame.h.

#ifndef CONTENT_PUBLIC_BROWSER_ARX_HIDDEN_FRAME_H_
#define CONTENT_PUBLIC_BROWSER_ARX_HIDDEN_FRAME_H_

#include "content/common/content_export.h"

namespace content {

class WebContents;

// DEV-1539: while `keeps`, hiding the page's current view keeps its compositor,
// CAContext and last frame, as an occluded window's page keeps them, so the
// page shows at once when it's back in a window. The renderer is hidden all the
// same. Off, a page hidden now drops what it kept. Memory pressure and the
// view's destruction drop it too. It belongs to the current view: a navigation
// that swaps the view needs it set again. UI thread.
CONTENT_EXPORT void ArxSetKeepsHiddenFrame(WebContents* contents, bool keeps);

// Whether the page is hidden and still holds its last frame that way.
CONTENT_EXPORT bool ArxHoldsHiddenFrame(WebContents* contents);

}  // namespace content

#endif  // CONTENT_PUBLIC_BROWSER_ARX_HIDDEN_FRAME_H_
