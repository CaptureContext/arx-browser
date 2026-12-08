"""`chrome.action.openPopup` opens the extension's popup in Arx (DEV-1489).

`action.openPopup` looks for the active Chrome browser window to show the popup
under its toolbar button. An Arx page has none, so the call answered "Could not
find an active browser window" and nothing opened. iCloud Passwords relies on
it: until it is paired in a profile, its row in a sign-in field ("Enable
Password AutoFill. Click here to allow iCloud Passwords to AutoFill your
passwords.") calls `chrome.action.openPopup()` on click, to show the popup that
pairs it with the Mac. Its fallback, `window.open` of its own popup page from
that frame, is a page Arx doesn't let a web page open, so the click did nothing.

This overlay asks Arx first when the call asks for the current window, the
form iCloud Passwords uses. `extension_window_bridge.mm` opens the action's
default popup the way the app's own popup with no page under it opens (DEV-1371),
hanging from the top of the key window when that window shows the profile. As
in Chrome, no activeTab is granted, `action.onClicked` doesn't fire, an
inactive Arx answers Chrome's inactive-window error and an action without a
popup answers Chrome's no-popup error. A private profile, and a call that names
a window, keep Chrome's answer. Anchors are upstream text in
`extension_action_api.cc` (Chromium 158). If an anchor changes, the build stops.
"""
from .overlay import replace_once

SOURCE = "chrome/browser/extensions/api/extension_action/extension_action_api.cc"

INCLUDE = '#include "chrome/browser/extensions/api/extension_action/extension_action_api.h"\n'
HOOKS = '#include "chrome/browser/arx/extension_window_hooks.h"  // nogncheck\n'

# ActionOpenPopupFunction::Run, where the current window is looked up; the MV2
# browserAction.openPopup keeps Chrome's code, with its one-line lookup.
LOOKUP = """  if (window_id == extension_misc::kCurrentWindowId) {
    browser =
        FindActiveBrowserWindow(*profile, include_incognito_information());
"""

ARX_LOOKUP = """#if BUILDFLAG(IS_MAC)
  // Arx (DEV-1489): an Arx page has no Chrome browser window. The popup opens
  // as the app's own popup with no page under it, from the top of the window
  // that shows this profile, granting nothing, as Chrome's openPopup.
  if (window_id == extension_misc::kCurrentWindowId) {
    switch (arx::OpenExtensionActionPopup(browser_context(), *extension(),
                                          GetSenderWebContents())) {
      case arx::ExtensionPopupOpened::kLeftToChrome:
        break;
      case arx::ExtensionPopupOpened::kOpened:
        return RespondNow(NoArguments());
      case arx::ExtensionPopupOpened::kInactiveWindow:
        return RespondNow(Error(kOpenPopupInactiveWindow));
      case arx::ExtensionPopupOpened::kNoPopup:
        return RespondNow(Error(kNoActivePopup));
      case arx::ExtensionPopupOpened::kFailed:
        return RespondNow(Error(kFailedToOpenPopupGenericError));
    }
  }
#endif  // BUILDFLAG(IS_MAC)

""" + LOOKUP


def patches():
    yield SOURCE, INCLUDE, INCLUDE + HOOKS
    yield SOURCE, LOOKUP, ARX_LOOKUP


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
