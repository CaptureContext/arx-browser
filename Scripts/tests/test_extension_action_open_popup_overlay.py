"""chrome.action.openPopup reaches Arx when Chrome has no browser window (DEV-1489)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.engine import extension_action_open_popup_overlay as overlay
from Scripts.engine.config import SOURCE

NATIVE = Path(__file__).resolve().parents[2] / "Packages/engine/Native"


def prepare(root):
    for relative, old, _ in overlay.patches():
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a") as stream:
            stream.write(old + "\n")


def snapshot(root):
    return {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}


class ExtensionActionOpenPopupOverlayTests(unittest.TestCase):
    def test_apply_is_repeatable_and_asks_arx_before_chrome_looks_for_a_window(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root)
            overlay.apply(root)
            first = snapshot(root)
            overlay.apply(root)
            self.assertEqual(first, snapshot(root))

            source = (root / overlay.SOURCE).read_text()
            self.assertEqual(source.count('#include "chrome/browser/arx/extension_window_hooks.h"  // nogncheck'), 1)
            self.assertEqual(source.count("arx::OpenExtensionActionPopup("), 1)
            # Arx is asked before Chrome's window lookup, which finds none for an Arx page.
            self.assertLess(source.index("arx::OpenExtensionActionPopup("), source.index(overlay.LOOKUP))
            # Each answer is Chrome's own; a profile Arx leaves falls through to Chrome.
            for answer in ("return RespondNow(NoArguments());",
                           "return RespondNow(Error(kOpenPopupInactiveWindow));",
                           "return RespondNow(Error(kNoActivePopup));",
                           "return RespondNow(Error(kFailedToOpenPopupGenericError));"):
                self.assertIn(answer, source)
            self.assertIn("case arx::ExtensionPopupOpened::kLeftToChrome:\n        break;", source)

    def test_every_changed_anchor_fails_closed(self):
        for index, (relative, old, _) in enumerate(overlay.patches()):
            with self.subTest(index=index), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prepare(root)
                path = root / relative
                path.write_text(path.read_text().replace(old, "changed upstream\n"))
                with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                    overlay.apply(root)

    def test_the_engine_fingerprint_and_preparation_cover_the_overlay(self):
        from Scripts.engine import artifact

        self.assertIn("Scripts/engine/extension_action_open_popup_overlay.py",
                      Path(artifact.__file__).read_text())
        preparation = (Path(__file__).resolve().parents[1] / "engine/overlay.py").read_text()
        self.assertIn("apply_extension_action_open_popup(source)", preparation)

    def test_the_bridge_opens_the_pageless_popup_for_this_profile_only(self):
        bridge = (NATIVE / "extension_window_bridge.mm").read_text()
        start = bridge.index("ExtensionPopupOpened OpenExtensionActionPopup(")
        body = bridge[start:bridge.index("\n}\n", start)]
        # Private profiles and contexts Arx doesn't own stay with Chrome.
        self.assertIn("context->IsOffTheRecord()", body)
        self.assertIn("CurrentExtensionProfileKey(profile)", body)
        # Only a key window showing this profile hosts it: never another profile's window.
        self.assertIn("ActivePopupWindow(context, sender)", body)
        self.assertIn("return ExtensionPopupOpened::kInactiveWindow;", body)
        # The page-less popup: no activeTab grant and no action.onClicked.
        self.assertIn("OpenPagelessExtensionPopup(profile, *key, extension.id()", body)
        self.assertNotIn("RunAction", body)
        window = bridge[bridge.index("NSWindow* ActivePopupWindow("):start]
        self.assertIn("NSApp.active", window)
        self.assertIn("sender->GetBrowserContext() == context", window)
        self.assertIn("ProfilePages(context)", window)

    @unittest.skipUnless((SOURCE / overlay.SOURCE).is_file(), "needs the prepared Chromium tree")
    def test_each_anchor_is_unique_in_the_pinned_source(self):
        text = (SOURCE / overlay.SOURCE).read_text()
        for _, old, new in overlay.patches():
            self.assertTrue(text.count(old) == 1 or text.count(new) == 1, old)


if __name__ == "__main__":
    unittest.main()
