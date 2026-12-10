"""DEV-1489: Apple's iCloud Passwords extension (and any extension that takes over passwords) works in Arx pages."""

import pathlib
import re
import unittest

NATIVE = pathlib.Path(__file__).resolve().parents[2] / "Packages/engine/Native"
BRIDGE = NATIVE / "autofill_bridge.mm"


class ExtensionPasswordsTests(unittest.TestCase):
    def setUp(self):
        self.source = BRIDGE.read_text()

    def test_an_extension_that_turned_passwords_off_owns_them(self):
        body = re.search(r"static bool PasswordsHandedToExtension\(.*?\n  \}\n", self.source, re.S)
        self.assertIsNotNone(body)
        body = body.group(0)
        self.assertIn("password_manager::prefs::kCredentialsEnableService", body)
        self.assertIn("IsExtensionControlled()", body)
        self.assertIn("!service->GetValue()->GetBool()", body)

    def test_only_sign_in_suggestions_step_aside(self):
        body = re.search(r"static bool SignIn\(.*?\n  \}\n", self.source, re.S).group(0)
        self.assertIn("Kind::kPassword", body)
        self.assertIn("Kind::kPasskey", body)
        self.assertNotIn("Kind::kAddress", body)
        self.assertNotIn("Kind::kCard", body)

    def test_show_takes_them_without_presenting(self):
        show = re.search(r"  bool Show\(content::WebContents\* contents.*?\n  \}\n", self.source, re.S).group(0)
        # Sign-in suggestions, or any list in a field the extension owns (Arx's key shows there instead).
        guard = show.index("PasswordsHandedToExtension(contents) && (SignIn(args.suggestions) || owned_field)")
        # Taken (true, so Chrome's popup stays closed) and hidden before a session is stored.
        stored = show.index("Showing& session = sessions[*page];")
        self.assertLess(guard, stored)
        self.assertIn('TellHidden(*page, nullptr, "extension");\n      return true;\n    }', show[guard:stored])


class WebNavigationTests(unittest.TestCase):
    """The extension maps a page's frames to sites with chrome.webNavigation."""

    def test_pages_get_chromes_web_navigation_observer(self):
        source = (NATIVE / "extensions_bridge.mm").read_text()
        helpers = re.search(r"void AttachExtensionHelpers\(.*?\n\}\n", source, re.S).group(0)
        self.assertIn("extensions::WebNavigationTabObserver::CreateForWebContents(contents);", helpers)
        self.assertIn('"//chrome/browser/extensions/api/web_navigation",',
                      (NATIVE / "BUILD.gn").read_text())


if __name__ == "__main__":
    unittest.main()
