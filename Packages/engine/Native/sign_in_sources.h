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
  // DEV-1487: what was typed before (autocomplete) and the page's own list
  // (<datalist>) stay out of sign-in fields. Unset shows them.
  kHidesTyped = 1u << 7,
  kHidesListed = 1u << 8,
  // Bits 9-11: the typed-before limit; bits 12-26: the sources' order.
  // DEV-1487: the list's footer rows, each a switch on the Passwords and
  // Passkeys page: the row that opens the Passwords app (grouped lists),
  // Chromium's passkey from another device, and Manage Passwords.
  kHidesOpenPasswords = 1u << 27,
  kHidesAnotherDevice = 1u << 28,
  kHidesManagePasswords = 1u << 29,
};

// DEV-1487: the sources a sign-in field's list orders, numbered as the route's
// order slots name them.
enum class SignInSource : uint32_t {
  kNone = 0,
  kApplePasswords = 1,
  kPasskeys = 2,
  kSaved = 3,
  kTyped = 4,
  kListed = 5,
};

// DEV-1487: how many typed-before rows a sign-in field shows, from bits 9-11:
// 0 all, then 1 none, 2 one, 3 three, 4 five, 5 two, 6 four. -1 for all.
inline int TypedLimit(uint32_t suggestions) {
  switch ((suggestions >> 9) & 0x7u) {
    case 1: return 0;
    case 2: return 1;
    case 3: return 3;
    case 4: return 5;
    case 5: return 2;
    case 6: return 4;
    default: return -1;
  }
}

// DEV-1487: where `source` is in the route's order, from bits 12-26: five
// 3-bit slots from the first, an empty slot ending them. A source the route
// doesn't place comes after the ones it does, in the default order.
inline int SourceRank(uint32_t suggestions, SignInSource source) {
  for (int slot = 0; slot < 5; ++slot) {
    const uint32_t id = (suggestions >> (12 + 3 * slot)) & 0x7u;
    if (id == 0) break;
    if (id == static_cast<uint32_t>(source)) return slot;
  }
  return 5 + static_cast<int>(source);
}

// DEV-1487: whether the route carries an order of its own.
inline bool HasOrder(uint32_t suggestions) {
  return ((suggestions >> 12) & 0x7u) != 0;
}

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
