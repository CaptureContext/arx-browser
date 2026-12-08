"""Arx's own passkey sheet, and where passkey requests go (DEV-1442, DEV-1482, DEV-1488).

Chrome shows a WebAuthn request that needs a person through
`AuthenticatorRequestDialogViewController::Create`, which builds a views dialog
and shows it web-modal on the page. In Arx that dialog is hosted by ConsentHost,
which closes every web-modal dialog of a page the moment the page stops counting
as visible (another tab, an occluded or miniaturized window, the view moving).
Closing the dialog doesn't end the request: the page waits with no sheet until
its own timeout, and the sign-in fails (DEV-1482).

`Create` now asks an embedder factory first. `passkey_sheet_bridge.mm` returns
a controller for Arx pages that draws nothing itself and hands each step of
Chrome's `AuthenticatorRequestDialogModel` to the app, which shows it as a
window sheet. Pages that aren't Arx's, and an app that doesn't draw passkey
sheets, keep Chrome's dialog.

The setting in Settings › Privacy › Passkeys reaches two more places:

- `AuthenticatorRequestDialogController`: with Apple Passwords chosen, a modal
  request goes straight to iCloud Keychain (macOS's passkey prompt) unless the
  page asks only for passkeys iCloud Keychain doesn't have, and macOS's Cancel
  cancels instead of starting over. With Always ask, Chrome's own shortcuts
  straight to iCloud Keychain show Arx's sheet first.
- `ChromeAuthenticatorRequestDelegate::ConfigureICloudKeychain`: with Chromium
  chosen, iCloud Keychain isn't offered, in the sheet or in autofill.

The hooks are declared in the dependency-free `chrome/browser/arx/passkey_sheet_hooks.h`;
each setter is defined next to its call site. Every edit anchors on upstream
lines only; a changed anchor stops the build.
"""
from .overlay import replace_once

VIEWS = "chrome/browser/ui/views/webauthn/authenticator_request_dialog_view_controller_views.cc"
CONTROLLER = "chrome/browser/webauthn/authenticator_request_dialog_controller.cc"
DELEGATE = "chrome/browser/webauthn/chrome_authenticator_request_delegate.cc"

HOOKS = '#include "chrome/browser/arx/passkey_sheet_hooks.h"  // nogncheck\n'

VIEWS_INCLUDE = '#include "chrome/browser/ui/views/webauthn/sheet_view_factory.h"\n'

CREATE = """// static
std::unique_ptr<AuthenticatorRequestDialogViewController>
AuthenticatorRequestDialogViewController::Create(
    content::WebContents* web_contents,
    AuthenticatorRequestDialogModel* model) {
"""

ARX_CREATE = """namespace {
arx::PasskeySheetFactory g_arx_passkey_sheet = nullptr;
}  // namespace

void arx::SetPasskeySheetFactory(PasskeySheetFactory factory) {
  g_arx_passkey_sheet = factory;
}

// static
std::unique_ptr<AuthenticatorRequestDialogViewController>
AuthenticatorRequestDialogViewController::Create(
    content::WebContents* web_contents,
    AuthenticatorRequestDialogModel* model) {
  // Arx (DEV-1442): an Arx page gets Arx's own sheet, driven by `model`, in
  // place of a web-modal dialog that ConsentHost would close (DEV-1482).
  if (g_arx_passkey_sheet) {
    if (auto sheet = g_arx_passkey_sheet(web_contents, model)) {
      return sheet;
    }
  }
"""

CONTROLLER_INCLUDE = '#include "chrome/browser/webauthn/authenticator_request_dialog_controller.h"\n'

START_FLOW = """void AuthenticatorRequestDialogController::StartFlow(
    TransportAvailabilityInfo transport_availability,
    PasswordCredentials passwords) {
"""

ARX_START_FLOW = """namespace {
arx::PasskeySource g_arx_passkey_source = arx::PasskeySource::kAlwaysAsk;
}  // namespace

void arx::SetPasskeySource(PasskeySource source) {
  g_arx_passkey_source = source;
}

arx::PasskeySource arx::CurrentPasskeySource() {
  return g_arx_passkey_source;
}

""" + START_FLOW

GUIDED_FLOW = """  constexpr bool kIsMac = BUILDFLAG(IS_MAC);

  if (pending_step_) {
"""

ARX_GUIDED_FLOW = """  constexpr bool kIsMac = BUILDFLAG(IS_MAC);

  // Arx (DEV-1488): Settings › Privacy › Passkeys.
  if (!pending_step_ && ui_presentation() == UIPresentation::kModal &&
      transport_availability_.has_icloud_keychain && allow_icloud_keychain_) {
    using Recognized = device::FidoRequestHandlerBase::RecognizedCredential;
    const bool icloud_lacks_allowed =
        !transport_availability_.has_empty_allow_list &&
        transport_availability_.has_icloud_keychain_credential ==
            Recognized::kNoRecognizedCredential;
    const Mechanism* arx_priority =
        model_->priority_mechanism_index
            ? &model_->mechanisms[*model_->priority_mechanism_index]
            : nullptr;
    const Mechanism::Credential* arx_priority_credential =
        arx_priority ? std::get_if<Mechanism::Credential>(&arx_priority->type)
                     : nullptr;
    switch (arx::CurrentPasskeySource()) {
      case arx::PasskeySource::kApplePasswords:
        // Straight to macOS's passkey prompt, unless the page asks only for
        // passkeys iCloud Keychain doesn't have (a security key's, say).
        if (!icloud_lacks_allowed) {
          StartICloudKeychain();
          return;
        }
        break;
      case arx::PasskeySource::kAlwaysAsk:
        // Chrome would go straight to iCloud Keychain below; ask first.
        if ((arx_priority_credential &&
             arx_priority_credential->value().source ==
                 AuthenticatorType::kICloudKeychain) ||
            (arx_priority &&
             std::holds_alternative<Mechanism::ICloudKeychain>(
                 arx_priority->type))) {
          SetCurrentStep(Step::kSelectPriorityMechanism);
          return;
        }
        if (!arx_priority && !model_->mechanisms.empty() &&
            !transport_availability_.has_empty_allow_list &&
            transport_availability_.has_icloud_keychain_credential ==
                Recognized::kHasRecognizedCredential) {
          SetCurrentStep(Step::kMechanismSelection);
          return;
        }
        break;
      case arx::PasskeySource::kChromium:
        break;
    }
  }

  if (pending_step_) {
"""

CONSENT_DENIED = "    if (did_trigger_automatically && model_->mechanisms.size() > 1) {\n"

ARX_CONSENT_DENIED = """    // Arx (DEV-1488): with Apple Passwords chosen, Cancel in macOS's prompt
    // cancels; starting over would open the same prompt again.
    if (did_trigger_automatically && model_->mechanisms.size() > 1 &&
        arx::CurrentPasskeySource() != arx::PasskeySource::kApplePasswords) {
"""

DELEGATE_INCLUDE = '#include "base/check.h"\n#include "base/check_op.h"\n'

ALLOW_ICLOUD = """  dialog_controller_->set_allow_icloud_keychain(
      request_source == RequestSource::kWebAuthentication);
"""

ARX_ALLOW_ICLOUD = """  // Arx (DEV-1488): with Chromium chosen in Settings › Privacy › Passkeys,
  // Apple Passwords isn't offered.
  dialog_controller_->set_allow_icloud_keychain(
      request_source == RequestSource::kWebAuthentication &&
      arx::CurrentPasskeySource() != arx::PasskeySource::kChromium);
"""


def patches():
    yield VIEWS, VIEWS_INCLUDE, VIEWS_INCLUDE + HOOKS
    yield VIEWS, CREATE, ARX_CREATE
    yield CONTROLLER, CONTROLLER_INCLUDE, CONTROLLER_INCLUDE + "\n" + HOOKS
    yield CONTROLLER, START_FLOW, ARX_START_FLOW
    yield CONTROLLER, GUIDED_FLOW, ARX_GUIDED_FLOW
    yield CONTROLLER, CONSENT_DENIED, ARX_CONSENT_DENIED
    yield DELEGATE, DELEGATE_INCLUDE, DELEGATE_INCLUDE + HOOKS
    yield DELEGATE, ALLOW_ICLOUD, ARX_ALLOW_ICLOUD


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
