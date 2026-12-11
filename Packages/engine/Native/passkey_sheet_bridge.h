#ifndef ARX_PASSKEY_SHEET_BRIDGE_H_
#define ARX_PASSKEY_SHEET_BRIDGE_H_

#include <cstddef>
#include <cstdint>

// DEV-1442 passkey sheets, exported outside the ABI table so engines built
// before them still load. Main thread, while the engine runs.
//
// A website's passkey request (navigator.credentials.get or create) that needs
// a person reaches the app as one sheet per page, named by a token, in place of
// Chrome's web-modal WebAuthn dialog. Chrome's AuthenticatorRequestDialogModel
// still drives every step; the app draws the step and answers it. Without a
// handler Chrome's own dialog shows, as before.
//
// The sheet is not a web-modal dialog, so ConsentHost's CloseAllDialogs (a tab
// hidden or occluded, its view moved) no longer closes it under a pending
// request (DEV-1482). It ends when the request moves to a step with no sheet
// (macOS's own passkey prompt, done, cancelled) or the page goes away.

// The page's sheet opened, changed (a new step, new options, buttons enabled)
// or closed (`open` false). Posted.
typedef void (*ArxPasskeySheetHandler)(void* context, uint64_t page, uint64_t token, bool open);

// What the person did on the sheet.
enum ArxPasskeySheetAction : int32_t {
  // Cancel, Close or Escape. Any revision.
  kArxPasskeySheetCancel = 0,
  // The step's main button (Continue, Try Again, Turn On Bluetooth…).
  kArxPasskeySheetAccept = 1,
  // "Use a different passkey", "Other ways": back to the list of routes.
  kArxPasskeySheetBack = 2,
  // One of "mechanisms", by index.
  kArxPasskeySheetChooseMechanism = 3,
  // One of "accounts", by index.
  kArxPasskeySheetChooseAccount = 4,
  // A security key's PIN, with its confirmation when setting or changing one.
  kArxPasskeySheetEnterPin = 5,
};

extern "C" {
__attribute__((visibility("default")))
void ArxEngineSetPasskeySheetHandler(ArxPasskeySheetHandler handler, void* context);

// The page's open sheet as NUL-terminated JSON: {"token", "revision" (both
// strings), "step" ("mechanisms", "priority", "accounts", "phone", "pin" or
// "message"), "stage" (Chrome's step name), "site", "create", "title",
// "description", "details" [string], "error", "hint", "busy", "accept" (label,
// "" when hidden), "acceptEnabled", "cancel", "back" (labels, "" when hidden),
// "mechanisms" [{"name", "detail", "kind" ("applePasswords", "phone",
// "securityKey", "thisDevice", "password", "other")}], "priority" (index or
// -1), "accounts" [{"name", "displayName"}], "qr" (the phone's code, or ""),
// "securityKey" (true when a security key also works while the code is up),
// "pin" {"mode" ("entry", "setup", "change"), "minimumLength", "attempts" (-1
// unknown)} or null}. Writes it when `capacity` is larger and returns its
// length either way; 0 when the page has no sheet.
__attribute__((visibility("default")))
size_t ArxEngineCopyPasskeySheet(uint64_t page, char* buffer, size_t capacity);

// Acts on the sheet the person saw: `revision` must be the sheet's current one
// except for Cancel. `index` names a mechanism or account; `pin` and
// `confirmation` are UTF-8 (confirmation may be null when entering a PIN).
// False for a stale token or revision, a bad index or an action the step
// doesn't offer; the sheet stays.
__attribute__((visibility("default")))
bool ArxEnginePasskeySheetAct(uint64_t page, uint64_t token, uint64_t revision, int32_t action,
                              uint32_t index, const char* pin, const char* confirmation);

// The app-wide passkey source (DEV-1488): 0 always ask, 1 Apple Passwords,
// 2 Chromium, for profiles without a route of their own
// (ArxEngineSetSignInRoute, DEV-1492). Applies to requests that start afterwards.
__attribute__((visibility("default")))
void ArxEngineSetPasskeySource(int32_t source);
}

#endif  // ARX_PASSKEY_SHEET_BRIDGE_H_
