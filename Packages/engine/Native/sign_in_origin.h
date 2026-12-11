#ifndef ARX_SIGN_IN_ORIGIN_H
#define ARX_SIGN_IN_ORIGIN_H

#include <string_view>

namespace arx {

// DEV-1530: whether Arx's sign-in providers (its passwords, passkeys, Apple
// Passwords, strong passwords, verification codes) are asked about a field of
// a frame with this origin. Secure origins as Chromium has them, narrowed to
// the web: https, or loopback over http, where `loopback` is Chromium's own
// net::IsLocalhost (localhost, *.localhost, 127.0.0.0/8 and [::1]), the
// loopback step of net::IsOriginPotentiallyTrustworthy. Nothing else over
// http: no LAN addresses, and neither file: nor the origins a
// --unsafely-treat-insecure-origin-as-secure list adds. Pages with
// certificate errors never get here: Chromium's password manager parses no
// form on them.
inline bool AsksSignInProviders(std::string_view scheme, std::string_view host, bool loopback) {
  if (host.empty()) return false;
  if (scheme == "https") return true;
  return scheme == "http" && loopback;
}

}  // namespace arx

#endif  // ARX_SIGN_IN_ORIGIN_H
