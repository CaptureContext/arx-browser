#ifndef ARX_PASSKEY_SHEET_HOOKS_H_
#define ARX_PASSKEY_SHEET_HOOKS_H_

#include <memory>

// DEV-1442, DEV-1488. Dependency-free so Chromium's WebAuthn sources can include
// it; each setter is defined next to its call site by passkey_sheet_overlay.py.
// All of it runs on the UI thread.
class AuthenticatorRequestDialogViewController;
struct AuthenticatorRequestDialogModel;
namespace content { class WebContents; }

namespace arx {
// Called by AuthenticatorRequestDialogViewController::Create before Chrome
// builds its views dialog. A non-null controller is Arx's own sheet for the
// request and replaces Chrome's; null leaves the request to Chrome.
using PasskeySheetFactory = std::unique_ptr<AuthenticatorRequestDialogViewController> (*)(
    content::WebContents* contents, AuthenticatorRequestDialogModel* model);
void SetPasskeySheetFactory(PasskeySheetFactory factory);

// Where a website's passkey requests go (Settings › Privacy › Passkeys).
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
void SetPasskeySource(PasskeySource source);
PasskeySource CurrentPasskeySource();
}  // namespace arx

#endif  // ARX_PASSKEY_SHEET_HOOKS_H_
