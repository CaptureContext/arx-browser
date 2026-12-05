#ifndef ARX_PAGE_RECORDING_BRIDGE_H_
#define ARX_PAGE_RECORDING_BRIDGE_H_

#include <stdint.h>

#include "chrome/browser/arx/ChromiumBridge.h"

namespace content { class WebContents; }

// DEV-870. A page's frames for a video, real time (Page.startScreencast) or
// frame by frame on a clock the page runs on (a script Arx installs, and
// ArxEngineCapturePageRegion for each frame). The structs, statuses and
// function types are in ChromiumBridge.h, outside the ABI table.

namespace arx {
// Whether a recording reads `contents` now. Main thread.
bool RecordsPage(content::WebContents* contents);
// Shutdown only: ends every recording without calling the app back.
void StopPageRecordings();
}  // namespace arx

extern "C" {
__attribute__((visibility("default")))
ArxPageRecordingStartStatus ArxEngineStartPageRecording(uint64_t page, uint64_t request,
                                                        const ArxPageRecordingOptions* options,
                                                        ArxPageRecordingFrameCallback frame,
                                                        ArxPageRecordingEndCallback ended,
                                                        void* context);

__attribute__((visibility("default")))
bool ArxEngineRequestPageRecordingFrame(uint64_t request);

__attribute__((visibility("default")))
void ArxEngineStopPageRecording(uint64_t request);
}

#endif  // ARX_PAGE_RECORDING_BRIDGE_H_
