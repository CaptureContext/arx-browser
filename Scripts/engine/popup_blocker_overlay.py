"""Keep the popup blocker on Arx pages, which have no Chrome tab (Chromium 158).

Until Chromium 157 `blocked_content::PopupBlockerTabHelper` was WebContents user data:
Arx created one for each page that hosts content (`CreateForWebContents`), Chromium's
`MaybeBlockPopup` found it through `FromWebContents` and queued the blocked popup there, and
Arx's popup menu listed and opened them. Chromium 158 made it a tab feature: Chrome's
`TabFeatures` builds it with the tab's `tabs::TabInterface`, and `FromWebContents` looks it
up only through `TabInterface::MaybeGetFromContents`. Arx pages aren't Chrome tabs, so the
lookup finds nothing, and `MaybeBlockPopup` then lets every popup through.

A page without a tab can now own its helper as WebContents user data again, together with
the `ui::UnownedUserDataHost` the helper registers in (`CreateForWebContentsWithoutTab`,
`RemoveFromWebContentsWithoutTab`), and `FromWebContents` falls back to it when there's no
tab. Every caller that finds the helper through `FromWebContents` (the popup blocker itself,
page-specific content settings, Arx's popup menu) sees it as before. Chrome's own tabs are
unchanged: they keep the helper `TabFeatures` made, and the fallback refuses to make a second.

If an anchor changes, the build stops.
"""
from .overlay import replace_once

HEADER = "components/blocked_content/popup_blocker_tab_helper.h"
SOURCE = "components/blocked_content/popup_blocker_tab_helper.cc"

HEADER_LOOKUP = """  static PopupBlockerTabHelper* FromWebContents(
      content::WebContents* web_contents);
"""

ARX_HEADER_LOOKUP = HEADER_LOOKUP + """
  // Arx: a page without Chrome's TabInterface owns its helper, and the host it
  // registers in, as WebContents user data; FromWebContents falls back to it.
  // Creating is a no-op when the page already has a helper.
  PopupBlockerTabHelper(ui::UnownedUserDataHost& host,
                        content::WebContents* web_contents);
  static void CreateForWebContentsWithoutTab(content::WebContents* web_contents);
  static void RemoveFromWebContentsWithoutTab(
      content::WebContents* web_contents);
"""

SOURCE_INCLUDE = '#include "ui/base/mojom/window_open_disposition.mojom.h"\n'

ARX_SOURCE_INCLUDE = SOURCE_INCLUDE + '#include "ui/base/unowned_user_data/unowned_user_data_host.h"\n'

DESTRUCTOR = "PopupBlockerTabHelper::~PopupBlockerTabHelper() = default;\n"

ARX_DESTRUCTOR = """PopupBlockerTabHelper::PopupBlockerTabHelper(
    ui::UnownedUserDataHost& host,
    content::WebContents* web_contents)
    : content::WebContentsObserver(web_contents),
      scoped_unowned_user_data_(host, *this) {
  blocked_content::SafeBrowsingTriggeredPopupBlocker::MaybeCreate(web_contents);
}

""" + DESTRUCTOR + """
namespace {

// Arx: the helper of a page without Chrome's TabInterface, with its host. The
// host outlives the helper registered in it.
const char kArxPopupBlockerKey[] = "arx_popup_blocker_tab_helper";

struct ArxPopupBlocker : public base::SupportsUserData::Data {
  explicit ArxPopupBlocker(content::WebContents* web_contents)
      : helper(host, web_contents) {}

  ui::UnownedUserDataHost host;
  PopupBlockerTabHelper helper;
};

}  // namespace

// static
void PopupBlockerTabHelper::CreateForWebContentsWithoutTab(
    content::WebContents* web_contents) {
  if (!web_contents || FromWebContents(web_contents)) {
    return;
  }
  web_contents->SetUserData(kArxPopupBlockerKey,
                            std::make_unique<ArxPopupBlocker>(web_contents));
}

// static
void PopupBlockerTabHelper::RemoveFromWebContentsWithoutTab(
    content::WebContents* web_contents) {
  if (web_contents) {
    web_contents->RemoveUserData(kArxPopupBlockerKey);
  }
}
"""

SOURCE_LOOKUP = """PopupBlockerTabHelper* PopupBlockerTabHelper::FromWebContents(
    content::WebContents* web_contents) {
  return web_contents
             ? From(tabs::TabInterface::MaybeGetFromContents(web_contents))
             : nullptr;
}
"""

ARX_SOURCE_LOOKUP = """PopupBlockerTabHelper* PopupBlockerTabHelper::FromWebContents(
    content::WebContents* web_contents) {
  if (!web_contents) {
    return nullptr;
  }
  if (PopupBlockerTabHelper* helper =
          From(tabs::TabInterface::MaybeGetFromContents(web_contents))) {
    return helper;
  }
  // Arx: a page without Chrome's TabInterface.
  auto* arx = static_cast<ArxPopupBlocker*>(
      web_contents->GetUserData(kArxPopupBlockerKey));
  return arx ? &arx->helper : nullptr;
}
"""


def patches():
    yield HEADER, HEADER_LOOKUP, ARX_HEADER_LOOKUP
    yield SOURCE, SOURCE_INCLUDE, ARX_SOURCE_INCLUDE
    yield SOURCE, DESTRUCTOR, ARX_DESTRUCTOR
    yield SOURCE, SOURCE_LOOKUP, ARX_SOURCE_LOOKUP


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
