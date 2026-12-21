#include "chrome/browser/arx/dark_pages_bridge.h"

#include <utility>

#include "base/strings/string_util.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_user_data.h"
#include "third_party/blink/public/common/web_preferences/web_preferences.h"
#include "third_party/blink/public/mojom/css/preferred_color_scheme.mojom-shared.h"
#include "url/gurl.h"

namespace arx {

// A page's tone and its sites', kept with its contents.
class DarkPagesData final : public content::WebContentsUserData<DarkPagesData> {
 public:
  ~DarkPagesData() override = default;

  PageTone tone = PageTone::kOriginal;
  // The sites that take another tone; the first that matches wins.
  std::vector<std::pair<std::string, PageTone>> sites;

 private:
  explicit DarkPagesData(content::WebContents* contents)
      : content::WebContentsUserData<DarkPagesData>(*contents) {}

  friend class content::WebContentsUserData<DarkPagesData>;
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(DarkPagesData);

namespace {

// Main thread. A plain value: base::NoDestructor rejects trivially
// destructible types.
PageTone g_default_tone = PageTone::kOriginal;

// The site of an http(s) address as KeptLoadedSite.site(of:) reads it: the
// lowercased host without a trailing dot or a leading "www.". IPv6 hosts keep
// their brackets, as GURL gives them. Empty for any other address.
std::string SiteOf(const GURL& url) {
  if (!url.SchemeIsHTTPOrHTTPS()) return std::string();
  std::string host = base::ToLowerASCII(url.host());
  if (base::EndsWith(host, ".")) host.pop_back();
  if (base::StartsWith(host, "www.") && host.size() > 4) host.erase(0, 4);
  return host;
}

bool Matches(const std::string& site, const std::string& listed) {
  return site == listed || base::EndsWith(site, "." + listed);
}

// The tone of the page's main document: its site's, else the page's, for an
// http(s) site. The blank document a page starts with takes the page's, so a
// dark page never flashes white before its first site loads; it has nothing
// to lighten. Any other address is left as it is.
PageTone ToneOf(content::WebContents* contents, const DarkPagesData& data) {
  const GURL& url = contents->GetPrimaryMainFrame()->GetLastCommittedURL();
  if (url.is_empty() || url.IsAboutBlank()) {
    return data.tone == PageTone::kLighten ? PageTone::kKeepLight : data.tone;
  }
  const std::string site = SiteOf(url);
  if (site.empty()) return PageTone::kOriginal;
  for (const auto& listed : data.sites) {
    if (Matches(site, listed.first)) return listed.second;
  }
  return data.tone;
}

DarkPagesData* DataOf(content::WebContents* contents) {
  if (!DarkPagesData::FromWebContents(contents)) {
    DarkPagesData::CreateForWebContents(contents);
  }
  return DarkPagesData::FromWebContents(contents);
}

}  // namespace

void SetDefaultDarkPages(bool enabled) {
  g_default_tone = enabled ? PageTone::kDarken : PageTone::kOriginal;
}

void SetDefaultPageTone(PageTone tone) {
  g_default_tone = tone;
}

void AttachDarkPages(content::WebContents* contents) {
  if (DarkPagesData::FromWebContents(contents)) return;
  auto* data = DataOf(contents);
  data->tone = g_default_tone;
  if (data->tone != PageTone::kOriginal) contents->NotifyPreferencesChanged();
}

void SetPageTones(content::WebContents* contents,
                  PageTone tone,
                  std::vector<std::pair<std::string, PageTone>> sites) {
  auto* data = DataOf(contents);
  const PageTone was = ToneOf(contents, *data);
  data->tone = tone;
  data->sites = std::move(sites);
  // Recomputing runs ApplyDarkPages again; only a change is worth a restyle.
  if (ToneOf(contents, *data) != was) contents->NotifyPreferencesChanged();
}

void SetDarkPages(content::WebContents* contents,
                  bool enabled,
                  std::vector<std::string> off_sites) {
  // An entry starting with "+" is a site kept dark; an off site wins over it,
  // so the off sites go first.
  std::vector<std::pair<std::string, PageTone>> sites;
  std::vector<std::pair<std::string, PageTone>> on_sites;
  for (auto& site : off_sites) {
    if (base::StartsWith(site, "+")) {
      if (site.size() > 1) on_sites.emplace_back(site.substr(1), PageTone::kDarken);
    } else {
      sites.emplace_back(std::move(site), PageTone::kOriginal);
    }
  }
  for (auto& site : on_sites) sites.push_back(std::move(site));
  SetPageTones(contents, enabled ? PageTone::kDarken : PageTone::kOriginal,
               std::move(sites));
}

bool ApplyDarkPages(content::WebContents* contents,
                    blink::web_pref::WebPreferences* prefs) {
  const auto* data = DarkPagesData::FromWebContents(contents);
  if (!data) return false;
  using Scheme = blink::mojom::PreferredColorScheme;
  // OverrideWebPreferences just computed Chrome's own values, and after a
  // navigation they stand: a page that goes back to Original keeps them.
  bool forced = false;
  Scheme scheme = prefs->preferred_color_scheme;
  Scheme scrollbars = prefs->preferred_root_scrollbar_color_scheme;
  switch (ToneOf(contents, *data)) {
    case PageTone::kOriginal:
      break;
    case PageTone::kDarken:
      // A site whose color-scheme includes dark gets its dark used scheme and
      // is darkened where it still draws light (DEV-1562,
      // page_tones_overlay.py). One with prefers-color-scheme rules gets them,
      // and Blink drops the forcing while they apply (DEV-1077).
      forced = true;
      scheme = scrollbars = Scheme::kDark;
      break;
    case PageTone::kDarkenDrawnLight:
      // The app measured the page light with its dark rules applied, so they
      // aren't a dark theme and the forcing stays over them. A light root
      // scrollbar scheme beside forced darkening and a dark preferred scheme
      // says so to Arx's Blink (page_tones_overlay.py). It changes no
      // scrollbar: a forced document's root has a dark used scheme, which its
      // scrollbars take when this preference isn't dark.
      forced = true;
      scheme = Scheme::kDark;
      scrollbars = Scheme::kLight;
      break;
    case PageTone::kKeepDark:
      scheme = scrollbars = Scheme::kDark;
      break;
    case PageTone::kLighten:
      // Forced with a light scheme is forced lightening to Arx's Blink.
      forced = true;
      scheme = scrollbars = Scheme::kLight;
      break;
    case PageTone::kKeepLight:
      scheme = scrollbars = Scheme::kLight;
      break;
  }
  const bool changed = prefs->force_dark_mode_enabled != forced ||
                       prefs->preferred_color_scheme != scheme ||
                       prefs->preferred_root_scrollbar_color_scheme != scrollbars;
  prefs->force_dark_mode_enabled = forced;
  prefs->preferred_color_scheme = scheme;
  prefs->preferred_root_scrollbar_color_scheme = scrollbars;
  return changed;
}

}  // namespace arx
