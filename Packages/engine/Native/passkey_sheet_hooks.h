#ifndef ARX_PASSKEY_SHEET_HOOKS_H_
#define ARX_PASSKEY_SHEET_HOOKS_H_

#include <memory>

// DEV-1442, DEV-1488, DEV-1492. Dependency-free so Chromium's WebAuthn sources
// can include it; each setter is defined next to its call site by
// passkey_sheet_overlay.py. All of it runs on the UI thread.
class AuthenticatorRequestDialogViewController;
struct AuthenticatorRequestDialogModel;
namespace content {
class RenderFrameHost;
class WebContents;
}  // namespace content

namespace arx {
// Called by AuthenticatorRequestDialogViewController::Create before Chrome
// builds its views dialog. A non-null controller is Arx's own sheet for the
// request and replaces Chrome's; null leaves the request to Chrome.
using PasskeySheetFactory = std::unique_ptr<AuthenticatorRequestDialogViewController> (*)(
    content::WebContents* contents, AuthenticatorRequestDialogModel* model);
void SetPasskeySheetFactory(PasskeySheetFactory factory);

// Where a website's passkey requests go (Settings › General › Autofill ›
// Passkeys, or the profile's own choice).
enum class PasskeySource : int {
  // Arx's sheet with every route, Apple Passwords included. Chrome's own
  // shortcuts straight to iCloud Keychain show the sheet first.
  kAlwaysAsk = 0,
  // Straight to the macOS passkey prompt; no Arx sheet unless iCloud Keychain
  // can't take the request.
  kApplePasswords = 1,
  // Arx's sheet without Apple Passwords: a phone, a tablet or a security key.
  kChromium = 2,
};
// The source for a request from `frame`'s profile (DEV-1492: each profile may
// override the app's choice). sign_in_sources.mm sets the resolver; without one,
// or for a null frame, it's kAlwaysAsk.
using PasskeySourceResolver = PasskeySource (*)(content::RenderFrameHost* frame);
void SetPasskeySourceResolver(PasskeySourceResolver resolver);
PasskeySource PasskeySourceFor(content::RenderFrameHost* frame);
}  // namespace arx

#endif  // ARX_PASSKEY_SHEET_HOOKS_H_
