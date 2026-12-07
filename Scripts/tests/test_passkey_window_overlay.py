"""Chromium's iCloud Keychain authenticator gets the window of an Arx page (DEV-558)."""

from pathlib import Path
import re
import shutil
import tempfile
import unittest

from Scripts.engine import passkey_window_overlay
from Scripts.engine.config import SOURCE

FIXTURE = Path(__file__).parent / "fixtures/passkey-window-overlay/chrome_authenticator_request_delegate.cc"


def prepare(root, origin=None):
    target = root / passkey_window_overlay.DELEGATE
    target.parent.mkdir(parents=True)
    shutil.copy2((origin / passkey_window_overlay.DELEGATE) if origin else FIXTURE, target)
    return target


def configure_window(source):
    return re.search(r"void ChromeAuthenticatorRequestDelegate::ConfigureNSWindow\(.*?\n}\n", source, re.S).group(0)


class PasskeyWindowOverlayTests(unittest.TestCase):
    def test_page_window_is_the_fallback_after_a_widget_window_and_apply_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            target = prepare(Path(directory))
            self.assertNotIn("GetTopLevelNativeWindow", FIXTURE.read_text())
            passkey_window_overlay.apply(Path(directory))
            first = target.read_text()
            passkey_window_overlay.apply(Path(directory))
            self.assertEqual(first, target.read_text())

            body = configure_window(first)
            # PWAs still stop first, as upstream does.
            self.assertLess(body.index("TYPE_APP"), body.index("GetTopLevelWidgetForNativeView"))
            # A Widget's window still wins and returns before the fallback.
            widget = body.index("discovery_factory->set_nswindow(window);\n      return;")
            fallback = body.index("web_contents->GetTopLevelNativeWindow()")
            self.assertLess(widget, fallback)
            self.assertEqual(body.count("GetTopLevelNativeWindow"), 1)
            self.assertIn("if (page_window) {\n    discovery_factory->set_nswindow(page_window);\n  }", body)
            self.assertEqual(body.count("set_nswindow("), 2)

    def test_changed_anchor_fails_closed(self):
        for _, anchor, _ in passkey_window_overlay.patches():
            lines = anchor.splitlines(keepends=True)
            for index, line in enumerate(lines):
                if not line.strip() or line.strip() in ("}", "{"):
                    continue
                changed = "".join(lines[:index] + [line.rstrip("\n") + " // changed upstream\n"] + lines[index + 1:])
                with self.subTest(line=line), tempfile.TemporaryDirectory() as directory:
                    target = prepare(Path(directory))
                    target.write_text(target.read_text().replace(anchor, changed, 1))
                    with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                        passkey_window_overlay.apply(Path(directory))

    @unittest.skipUnless((SOURCE / passkey_window_overlay.DELEGATE).is_file(), "no prepared Chromium tree")
    def test_anchor_matches_the_prepared_chromium_tree(self):
        with tempfile.TemporaryDirectory() as directory:
            target = prepare(Path(directory), origin=SOURCE)
            passkey_window_overlay.apply(Path(directory))
            self.assertIn("web_contents->GetTopLevelNativeWindow()", configure_window(target.read_text()))


if __name__ == "__main__":
    unittest.main()
