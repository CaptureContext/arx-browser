#ifndef ARX_DARK_PAGES_BRIDGE_H_
#define ARX_DARK_PAGES_BRIDGE_H_

#include <cstddef>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace blink::web_pref {
struct WebPreferences;
}  // namespace blink::web_pref

namespace content {
class WebContents;
}  // namespace content

namespace arx {
// DEV-1020 dark pages: Blink's forced darkening for the sites of Arx's pages
// that have no dark look of their own. A darkened page gets
// force_dark_mode_enabled and a dark preferred color scheme, so an element
// whose color-scheme includes dark gets its dark used scheme, `only light`
// opts out, and what still draws light is darkened by Blink's auto dark mode,
// on an element that declares dark too (DEV-1562, page_tones_overlay.py). A
// document with prefers-color-scheme: dark rules that apply is taken to have
// its own dark theme and isn't darkened (DEV-1077), until the app measures the
// page light with them and asks for kDarkenDrawnLight.
// Main thread.

// The setting a page starts with before the app sets its own: on or off. A new
// page that starts dark shows its blank document dark, so it never flashes
// white before its first site loads.
void SetDefaultDarkPages(bool enabled);

// Arx's own pages only: gives contents the default setting, before its first
// navigation.
void AttachDarkPages(content::WebContents* contents);

// DEV-1562 page tones: what a page look asks of a page. The numbers are the
// app's (ChromiumPageTone), so they never change.
enum class PageTone : int32_t {
  // Chrome's own values: the page follows the system's color scheme.
  kOriginal = 0,
  // A dark preferred color scheme and forced darkening, as dark pages were.
  kDarken = 1,
  // A light preferred color scheme and forced lightening: Blink reads forced
  // darkening with a light preferred scheme as lightening
  // (page_tones_overlay.py).
  kLighten = 2,
  // A dark preferred color scheme and nothing forced: a site that draws
  // itself dark.
  kKeepDark = 3,
  // A light preferred color scheme and nothing forced.
  kKeepLight = 4,
  // kDarken for a page the app measured light while its dark theme was asked
  // for: forced darkening that a document's own prefers-color-scheme: dark
  // rules don't turn off (DEV-1077), since they left the page light (Gmail has
  // two, for an icon and for spelling marks). Blink reads forced darkening and
  // a dark preferred scheme with a light root scrollbar scheme as this
  // (page_tones_overlay.py). An engine built before it refuses the number.
  kDarkenDrawnLight = 5,
};

// The tone a page starts with before the app sets its own.
void SetDefaultPageTone(PageTone tone);

// Sets contents' tone and the sites that take another, each a host as
// SetDarkPages reads it; the first entry that matches wins. Applies to the
// current document at once and to every later navigation.
void SetPageTones(content::WebContents* contents,
                  PageTone tone,
                  std::vector<std::pair<std::string, PageTone>> sites);

// Sets contents' dark pages: on or off, and the sites it stays off on, each a
// lowercased host without "www." that also covers its subdomains, as
// KeptLoadedSite matches. An entry that starts with "+" is instead a site kept
// dark while the page is off (DEV-1505 round 3, a page look of Dark); an off
// site wins over it. Applies to the current document at once and to every
// later navigation.
void SetDarkPages(content::WebContents* contents,
                  bool enabled,
                  std::vector<std::string> off_sites);

// From ChromeContentBrowserClient::OverrideWebPreferences and
// OverrideWebPreferencesAfterNavigation, after the color scheme is computed:
// gives an Arx page the color scheme and forcing of its main document's tone.
// Contents without a setting (Chrome's own, DevTools, extension pages) are
// left alone. Returns whether it changed prefs.
bool ApplyDarkPages(content::WebContents* contents,
                    blink::web_pref::WebPreferences* prefs);
}  // namespace arx

extern "C" {
// DEV-1020, outside the ABI table so engines built before it still load
// (ChromiumDarkPages.swift looks it up). Main thread, once the engine runs.
// page 0 sets the default for pages created later (off_sites is ignored);
// otherwise sets that page's, ordinary or private. off_sites is borrowed for
// the call. False for an unknown page or a site list over 4,096 entries.
__attribute__((visibility("default")))
bool ArxEngineSetPageDarkPages(uint64_t page,
                               bool enabled,
                               const char* const* off_sites,
                               size_t count);

// DEV-1562, outside the ABI table too; an app that finds it uses it in place
// of ArxEngineSetPageDarkPages, and offers the Light looks. tone is a
// PageTone. Each site is one digit, its PageTone, followed by the host; the
// first that matches wins. page 0 sets the default for pages created later
// (sites is ignored). False for an unknown page or tone, a site without a
// tone, or a list over 4,096 entries. An engine built before
// kDarkenDrawnLight returns false for it, and the app then asks for kDarken.
__attribute__((visibility("default")))
bool ArxEngineSetPageTones(uint64_t page,
                           int32_t tone,
                           const char* const* sites,
                           size_t count);
}

#endif  // ARX_DARK_PAGES_BRIDGE_H_
