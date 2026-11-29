"""Arx pages, which have no Chrome tab, keep their popup blocker (Chromium 158)."""

from pathlib import Path
import os
import tempfile
import unittest

from Scripts.engine import popup_blocker_overlay as overlay

PREPARED = Path(os.environ.get("ARX_PINNED_ENGINE_SOURCE")
                or Path(__file__).parents[2] / ".build/engine/helium-macos/build/src")


def prepare(root, patches):
    for relative, old, _ in patches:
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a") as stream:
            stream.write(old + "\n")


def snapshot(root):
    return {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}


class PopupBlockerOverlayTests(unittest.TestCase):
    def test_apply_is_repeatable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, overlay.patches())
            overlay.apply(root)
            first = snapshot(root)
            overlay.apply(root)
            self.assertEqual(first, snapshot(root))

    def test_a_page_without_a_tab_owns_its_helper_and_the_lookup_finds_it(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, overlay.patches())
            overlay.apply(root)
            header = (root / overlay.HEADER).read_text()
            source = (root / overlay.SOURCE).read_text()
            self.assertIn("static void CreateForWebContentsWithoutTab(content::WebContents* web_contents);", header)
            self.assertIn("static void RemoveFromWebContentsWithoutTab(", header)
            self.assertIn('#include "ui/base/unowned_user_data/unowned_user_data_host.h"', source)
            # The host is declared before the helper, so it outlives the helper registered in it.
            holder = source[source.index("struct ArxPopupBlocker"):]
            self.assertLess(holder.index("ui::UnownedUserDataHost host;"), holder.index("PopupBlockerTabHelper helper;"))
            # A Chrome tab's own helper wins, and no second helper is made for a page that has one.
            lookup = source[source.index("PopupBlockerTabHelper* PopupBlockerTabHelper::FromWebContents("):]
            self.assertLess(lookup.index("From(tabs::TabInterface::MaybeGetFromContents(web_contents))"),
                            lookup.index("GetUserData(kArxPopupBlockerKey)"))
            create = source[source.index("void PopupBlockerTabHelper::CreateForWebContentsWithoutTab("):]
            self.assertIn("if (!web_contents || FromWebContents(web_contents)) {", create[:create.index("\n}\n")])
            # The new constructor still starts Safe Browsing's popup blocker.
            constructor = source[source.index("    ui::UnownedUserDataHost& host,"):]
            self.assertIn("SafeBrowsingTriggeredPopupBlocker::MaybeCreate(web_contents);",
                          constructor[:constructor.index("\n}\n")])

    def test_every_changed_anchor_fails_closed(self):
        for index, (relative, old, _) in enumerate(overlay.patches()):
            with self.subTest(index=index), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prepare(root, overlay.patches())
                path = root / relative
                path.write_text(path.read_text().replace(old, "changed upstream\n"))
                with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                    overlay.apply(root)

    @unittest.skipUnless((PREPARED / overlay.SOURCE).is_file(), "no prepared engine tree")
    def test_anchors_or_edits_are_in_the_prepared_tree(self):
        for relative, old, new in overlay.patches():
            with self.subTest(old=old.splitlines()[0]):
                text = (PREPARED / relative).read_text()
                self.assertEqual(1, text.count(new) if new in text else text.count(old))

    def test_the_overlay_is_applied_compiled_and_identifies_the_engine(self):
        engine = Path(__file__).parents[1] / "engine"
        self.assertIn("apply_popup_blocker(source)", (engine / "overlay.py").read_text())
        self.assertIn('"Scripts/engine/popup_blocker_overlay.py"', (engine / "artifact.py").read_text())
        self.assertIn('"//components/blocked_content/popup_blocker_tab_helper.cc"', (engine / "build.py").read_text())


if __name__ == "__main__":
    unittest.main()
