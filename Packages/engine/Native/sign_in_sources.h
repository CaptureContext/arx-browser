#ifndef ARX_SIGN_IN_SOURCES_H_
#define ARX_SIGN_IN_SOURCES_H_

#include <stdint.h>

#ifdef __cplusplus
#include "chrome/browser/arx/passkey_sheet_hooks.h"

namespace content { class BrowserContext; }

namespace arx {
// What the autofill list offers in a sign-in field (DEV-1492), as flags.
enum SignInSuggestions : uint32_t {
  kOffersPasswords = 1u << 0,  // the profile's saved passwords
  kOffersPasskeys = 1u << 1,   // passkeys for the page's request
  kPasswordsLast = 1u << 2,    // saved passwords below everything else
  // DEV-1487: a sign-in field shows only the app's sign-in provider's rows;
  // Chromium's own suggestions, typed text included, stay out (and Chromium
  // keeps recording typed text as before).
  kProviderOnly = 1u << 3,
  // DEV-1487: a sign-in field's list opens on its sources, one row each, and
  // picking one shows its rows ("Always ask").
  kSourcesFirst = 1u << 4,
  // DEV-1487: a sign-in field's list shows passkeys and the provider's rows
  // as results, then the other sources below them, one row each to open
  // (Auto in experiment builds).
  kOtherSourcesBelow = 1u << 5,
  // DEV-1487: where an extension took over the profile's passwords, a sign-in
  // field shows Arx's key beside it, which opens Arx's list (the grouped one,
  // with the other sources) below the field, over the extension's own.
  kKeyButton = 1u << 6,
};

// One profile's route for sign-ins: where passkey requests go and what the
// autofill list offers. The app resolves each profile's choice against the
// app-wide one and sends the result; a profile it never named gets the default.
struct SignInRoute {
  PasskeySource passkeys = PasskeySource::kAlwaysAsk;
  uint32_t suggestions = kOffersPasswords | kOffersPasskeys;
};

// The route for `context`'s profile; a private profile follows the profile it
// belongs to. UI thread.
SignInRoute SignInRouteFor(content::BrowserContext* context);

// The default route's passkey source alone, for ArxEngineSetPasskeySource.
void SetDefaultPasskeySource(int32_t source);
}  // namespace arx

extern "C" {
#endif

// DEV-1492: one profile's route, or with a null `profile_key` the default
// route, which also forgets every profile's own: the app sends the default
// first, then each profile that chose differently. `passkey_source` is 0 always ask, 1 Apple
// Passwords, 2 Chromium; a negative one forgets the profile's route.
// `suggestions` is a set of arx::SignInSuggestions flags. Applies to requests
// and autofill lists that start afterwards. Main thread.
__attribute__((visibility("default")))
void ArxEngineSetSignInRoute(const char* profile_key, int32_t passkey_source,
                             uint32_t suggestions);

#ifdef __cplusplus
}
#endif

#endif  // ARX_SIGN_IN_SOURCES_H_
