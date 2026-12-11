#ifndef ARX_PROTECTED_MEDIA_BRIDGE_H_
#define ARX_PROTECTED_MEDIA_BRIDGE_H_

#include <cstddef>
#include <cstdint>

// DEV-877 WebKit pages, exported outside the ABI table so engines built before
// them still load (ChromiumOptionalExports.swift looks them up).
//
// Every entry point is main thread only.

// Reports a page whose frame asked for protected media (EME) key systems:
// `page` is the Arx page, `url` its main frame's committed URL (NUL-terminated
// UTF-8). Posted, never called inside Chromium's own call.
typedef void (*ArxProtectedMediaHandler)(void* context, uint64_t page, const char* url);

// DEV-1211: why a page is reported. A handler set with
// ArxEngineSetProtectedMediaReasonHandler hears it; ArxEngineSetProtectedMediaHandler's
// handler hears every report without it, as before.
enum {
  // The page can't play its protected media.
  ARX_PROTECTED_MEDIA_PLAYBACK_FAILED = 0,
  // Keys couldn't be created (or access was refused) before any media element
  // wanted keys: a bot check may do this, and so may a player that stops early.
  ARX_PROTECTED_MEDIA_KEYS_WITHOUT_MEDIA = 1,
};
typedef void (*ArxProtectedMediaReasonHandler)(void* context, uint64_t page, const char* url,
                                               int32_t reason);

// The cookies a URL's site would receive, as a NUL-terminated JSON array of
// {"name", "value", "domain", "path", "expires" (seconds since 1970, or null
// for a session cookie), "secure", "httpOnly", "sameSite" ("none", "lax",
// "strict" or "unspecified")}. Partitioned cookies are left out. `json` is
// borrowed for the call; a lost cookie manager answers "[]".
typedef void (*ArxSiteCookiesCallback)(void* context, const char* json, size_t length);

// DEV-1519: Widevine, the way Helium 0.23 ships it. Google's CDM comes from the
// component updater only after the person's consent, and a profile's
// `HELIUM_DRM` content setting decides which sites may use it (default Ask:
// none). Arx never shows Helium's own prompt; the app asks.
//
// `ready` says whether the CDM is installed and registered.
typedef void (*ArxWidevineCallback)(void* context, bool ready);

// A site's Widevine setting, or a profile's default with no origin.
enum {
  // An origin's exception is cleared; a profile's default goes back to Ask (no
  // site may use Widevine).
  ARX_WIDEVINE_SITE_DEFAULT = 0,
  ARX_WIDEVINE_SITE_ALLOW = 1,
  ARX_WIDEVINE_SITE_BLOCK = 2,
};

extern "C" {
// Sets or clears (NULL) the handler. One handler; a later call replaces it.
__attribute__((visibility("default")))
void ArxEngineSetProtectedMediaHandler(ArxProtectedMediaHandler handler, void* context);

// DEV-1211: sets or clears (NULL) a handler that hears each report's reason. It
// replaces a handler either setter set. Outside the ABI table; the app looks
// it up and falls back to ArxEngineSetProtectedMediaHandler on older engines.
__attribute__((visibility("default")))
void ArxEngineSetProtectedMediaReasonHandler(ArxProtectedMediaReasonHandler handler,
                                             void* context);

// Reads the cookies of `url` (http or https) from the store of `page`'s
// profile when `page` is an Arx page, otherwise from the loaded ordinary
// profile `profile_key` ("" or NULL for the legacy profile). False, and no
// callback, when neither is available or the URL isn't http(s). Otherwise
// `done` runs exactly once, later, on the main thread.
__attribute__((visibility("default")))
bool ArxEngineCopySiteCookies(const char* profile_key, uint64_t page, const char* url,
                              ArxSiteCookiesCallback done, void* context);

// DEV-1519: whether this engine was built with the Widevine component. Even so,
// a signed Arx whose helpers keep library validation can't load Google's CDM.
__attribute__((visibility("default")))
bool ArxEngineWidevineIsAvailable(void);

// DEV-1519: gives the person's consent and installs the CDM (`enabled`), or
// withdraws it and removes the CDM; a CDM already loaded stays until relaunch.
// False, and no callback, without the component or outside Arx. Otherwise
// `done` (optional) runs exactly once, later, on the main thread.
__attribute__((visibility("default")))
bool ArxEngineSetWidevineEnabled(bool enabled, ArxWidevineCallback done, void* context);

// DEV-1519: sets the loaded ordinary profile `profile_key`'s ("" or NULL for
// the legacy profile) Widevine setting for `origin` (an https URL; its origin
// is used), or its default when `origin` is NULL or empty, to one of
// ARX_WIDEVINE_SITE_*. A document picks it up when it next loads. False when
// the profile isn't loaded or the origin or setting is invalid.
__attribute__((visibility("default")))
bool ArxEngineSetWidevineSite(const char* profile_key, const char* origin, int32_t setting);

// DEV-1519: clears every site's Widevine setting in the loaded ordinary
// profile `profile_key`, leaving its default. False when it isn't loaded.
__attribute__((visibility("default")))
bool ArxEngineClearWidevineSites(const char* profile_key);
}

#endif  // ARX_PROTECTED_MEDIA_BRIDGE_H_
