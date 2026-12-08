#include "chrome/browser/arx/sign_in_sources.h"

#import <Foundation/Foundation.h>

#include <map>
#include <string>

#include "base/check.h"
#include "base/files/file_path.h"
#include "base/no_destructor.h"
#include "base/strings/string_util.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/render_frame_host.h"

// DEV-1492: each profile's sign-in route. The app resolves Settings › General ›
// Autofill and each profile's own choices and sends one route per profile;
// WebAuthn requests (through passkey_sheet_overlay.py's resolver) and the
// autofill list (autofill_bridge.mm) read it for the profile they run in.
// Nothing here reads or moves a credential.

namespace {

struct Routes {
  arx::SignInRoute fallback;
  // By the profile's key, as the app names profiles: "" for the default
  // profile's folder, the rest without their "Arx-" prefix.
  std::map<std::string, arx::SignInRoute> profiles;
};

Routes& State() {
  static base::NoDestructor<Routes> routes;
  return *routes;
}

arx::PasskeySource SourceOf(int32_t source) {
  switch (source) {
    case static_cast<int32_t>(arx::PasskeySource::kApplePasswords):
      return arx::PasskeySource::kApplePasswords;
    case static_cast<int32_t>(arx::PasskeySource::kChromium):
      return arx::PasskeySource::kChromium;
    default:
      return arx::PasskeySource::kAlwaysAsk;
  }
}

// The app's key for a profile folder: engine_bridge.mm's
// PageConsentRetainsProfile names "Default" for "" and "Arx-<key>" otherwise.
std::string KeyOf(Profile* profile) {
  const std::string folder = profile->GetPath().BaseName().AsUTF8Unsafe();
  if (folder == "Default") return "";
  if (base::StartsWith(folder, "Arx-")) return folder.substr(4);
  return folder;
}

arx::PasskeySource PasskeySourceForFrame(content::RenderFrameHost* frame) {
  return arx::SignInRouteFor(frame ? frame->GetBrowserContext() : nullptr).passkeys;
}

void InstallResolver() {
  static bool installed = false;
  if (installed) return;
  installed = true;
  arx::SetPasskeySourceResolver(&PasskeySourceForFrame);
}

}  // namespace

namespace arx {

SignInRoute SignInRouteFor(content::BrowserContext* context) {
  const Routes& routes = State();
  if (!context) return routes.fallback;
  Profile* profile = Profile::FromBrowserContext(context);
  if (!profile) return routes.fallback;
  auto found = routes.profiles.find(KeyOf(profile->GetOriginalProfile()));
  return found == routes.profiles.end() ? routes.fallback : found->second;
}

// passkey_sheet_bridge.mm's ArxEngineSetPasskeySource: the app-wide source,
// from apps that don't send routes.
void SetDefaultPasskeySource(int32_t source) {
  InstallResolver();
  State().fallback.passkeys = SourceOf(source);
}

}  // namespace arx

extern "C" void ArxEngineSetSignInRoute(const char* profile_key, int32_t passkey_source,
                                        uint32_t suggestions) {
  CHECK([NSThread isMainThread]);
  InstallResolver();
  Routes& routes = State();
  if (!profile_key) {
    // A new set of routes: every profile follows the default until named.
    routes.fallback.passkeys = SourceOf(passkey_source);
    routes.fallback.suggestions = suggestions;
    routes.profiles.clear();
    return;
  }
  if (passkey_source < 0) {
    routes.profiles.erase(profile_key);
    return;
  }
  routes.profiles[profile_key] = {SourceOf(passkey_source), suggestions};
}
