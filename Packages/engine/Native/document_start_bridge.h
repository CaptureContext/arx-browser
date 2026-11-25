#ifndef ARX_DOCUMENT_START_BRIDGE_H_
#define ARX_DOCUMENT_START_BRIDGE_H_

#include <cstdint>

namespace arx {
// DEV-1019 Hide Element: a script the app gives a page, run in the
// translation world (ISOLATED_WORLD_ID_ARX_TRANSLATION, the app's own isolated
// world) of each of the page's frames as its document commits, before the
// page's own scripts get far. The app's hidden-elements sheet rides on it: the
// script adopts a constructed sheet with one `display: none !important` rule
// per selector of the profile's lines for the frame's site, so the page's
// content security policy doesn't stop it. http(s), about:blank and
// about:srcdoc documents only; error pages never.
}  // namespace arx

extern "C" {
// Outside the ABI table, so engines built before it still load
// (ChromiumHiddenElementStyles.swift looks it up). Main thread, once the engine
// runs. `source` is a plain script, borrowed for the call; null or empty stops
// it. Applies from the next document on: the app applies a change to the
// current one itself. False for an unknown page or a script over 1 MiB.
__attribute__((visibility("default")))
bool ArxEngineSetPageDocumentStartScript(uint64_t page, const char* source);
}

#endif  // ARX_DOCUMENT_START_BRIDGE_H_
