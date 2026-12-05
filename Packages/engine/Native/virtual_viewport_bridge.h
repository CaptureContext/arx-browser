#ifndef ARX_VIRTUAL_VIEWPORT_BRIDGE_H_
#define ARX_VIRTUAL_VIEWPORT_BRIDGE_H_

#include <stdint.h>

#include "chrome/browser/arx/ChromiumBridge.h"

namespace content { class WebContents; }

// DEV-866. Pages that render with no window, at a size and pixel density the
// app chooses, and captures of a region of any page that renders. The structs,
// statuses and function types are in ChromiumBridge.h, outside the ABI table.

namespace arx {
// Whether `contents` has a virtual viewport now. Main thread.
bool HasVirtualViewport(content::WebContents* contents);
// Whether a region capture is reading `contents` until its DevTools work has
// physically returned (DEV-1125's CapturesPage). Main thread.
bool CapturesPageRegion(content::WebContents* contents);
// Shutdown only: ends every region capture and viewport.
void StopVirtualViewports();
}  // namespace arx

extern "C" {
__attribute__((visibility("default")))
ArxVirtualViewportStatus ArxEngineSetVirtualViewport(uint64_t page,
                                                     const ArxVirtualViewport* viewport);

__attribute__((visibility("default")))
bool ArxEngineGetVirtualViewport(uint64_t page, ArxVirtualViewport* viewport);

__attribute__((visibility("default")))
bool ArxEngineCapturePageRegion(uint64_t page, uint64_t request, const ArxPageRegion* region,
                                const ArxPageCaptureLimits* limits, ArxPageCaptureCallback done,
                                void* context);

__attribute__((visibility("default")))
void ArxEngineCancelPageRegionCapture(uint64_t request);
}

#endif  // ARX_VIRTUAL_VIEWPORT_BRIDGE_H_
