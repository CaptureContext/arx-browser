#ifndef ARX_PAGE_KEEP_BRIDGE_H_
#define ARX_PAGE_KEEP_BRIDGE_H_

#include <cstdint>

// DEV-1539. The hidden pages Settings › Advanced › Memory keeps ready, exported
// outside the ABI table so engines built before it still load
// (ChromiumPageKeep.swift looks them up). Main thread only.
extern "C" {
// `running` keeps the page out of Chromium's freezing (voting, Battery Saver
// and infinite tabs, which freezes background pages beyond the five last shown
// or opened). `drawn` keeps the page's compositor and last frame while it's
// hidden, until memory pressure drops them. Both last until the next call or
// the page closes, across its navigations. False for an unknown page.
__attribute__((visibility("default")))
bool ArxEngineSetPageKept(uint64_t page, bool running, bool drawn);

// Whether the page is hidden and still holds its last frame, so it shows it the
// moment its view joins a window again.
__attribute__((visibility("default")))
bool ArxEnginePageHoldsFrame(uint64_t page);

// Whether the page's current document has painted something of its own. False
// for an unloaded page, and for one loading again until its first content.
__attribute__((visibility("default")))
bool ArxEnginePageHasPainted(uint64_t page);
}

#endif  // ARX_PAGE_KEEP_BRIDGE_H_
