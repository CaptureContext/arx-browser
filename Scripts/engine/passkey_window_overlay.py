"""Give Chromium's iCloud Keychain authenticator the window of an Arx page (DEV-558).

`ChromeAuthenticatorRequestDelegate::ConfigureNSWindow` hands the WebAuthn
discovery factory the NSWindow of the page's top-level views Widget. Arx's
windows are AppKit ones with no Widget, so the factory never got a window and
`FidoDiscoveryFactory::MaybeCreatePlatformDiscovery` never created the iCloud
Keychain discovery (`device/fido/mac/icloud_keychain.mm`), which needs one to
anchor macOS's passkey sheet. When there is no Widget window, the delegate now
falls back to `WebContents::GetTopLevelNativeWindow`, which on macOS is the
window holding the page's view: Arx's own window for a shown page, none for a
page no window shows. A Widget window still comes first, and PWAs still
return early as upstream does.

macOS still decides whether Arx may use passkeys at all: the app needs the
`com.apple.developer.web-browser.public-key-credential` entitlement from its
provisioning profile, and the person allows it once in macOS's own prompt.
The patch anchors on upstream lines only; a changed anchor stops the build.
"""
from .overlay import replace_once

DELEGATE = "chrome/browser/webauthn/chrome_authenticator_request_delegate.cc"

WIDGET_WINDOW = """  const views::Widget* widget = views::Widget::GetTopLevelWidgetForNativeView(
      web_contents->GetNativeView());
  if (widget) {
    const gfx::NativeWindow window = widget->GetNativeWindow();
    if (window) {
      discovery_factory->set_nswindow(window);
    }
  }
}
"""

ARX_WINDOW = """  const views::Widget* widget = views::Widget::GetTopLevelWidgetForNativeView(
      web_contents->GetNativeView());
  if (widget) {
    const gfx::NativeWindow window = widget->GetNativeWindow();
    if (window) {
      discovery_factory->set_nswindow(window);
      return;
    }
  }
  // Arx (DEV-558): an embedder's AppKit window has no views Widget. Anchor
  // the iCloud Keychain sheet on the window holding the page's view instead;
  // a page no window shows gets none, and so no iCloud Keychain authenticator.
  const gfx::NativeWindow page_window = web_contents->GetTopLevelNativeWindow();
  if (page_window) {
    discovery_factory->set_nswindow(page_window);
  }
}
"""


def patches():
    yield DELEGATE, WIDGET_WINDOW, ARX_WINDOW


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
