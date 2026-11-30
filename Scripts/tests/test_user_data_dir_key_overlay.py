"""Arx's own data folder keeps the "v10" key and still reads "v11" (Chromium 158)."""

from pathlib import Path
import os
import tempfile
import unittest

from Scripts.engine import user_data_dir_key_overlay as overlay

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


class UserDataDirKeyOverlayTests(unittest.TestCase):
    def test_apply_is_repeatable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, overlay.patches())
            overlay.apply(root)
            first = snapshot(root)
            overlay.apply(root)
            self.assertEqual(first, snapshot(root))

    def test_arxs_browser_folder_is_the_default_and_reads_v11_below_v10(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, overlay.patches())
            overlay.apply(root)
            paths = (root / overlay.PATHS).read_text()
            self.assertIn("user_data_dir == default_user_data_dir ||", paths)
            self.assertIn('default_user_data_dir.Append(FILE_PATH_LITERAL("Browser"))', paths)
            providers = (root / overlay.PROVIDERS).read_text()
            arx = providers[providers.index("// Arx: data Arx 0.2.0 wrote"):providers.index("    } else {")]
            # "v11" decrypts only: its precedence is below the "v10" provider's 10.
            self.assertIn("/*precedence=*/5u", arx)
            self.assertIn('"v11", kArxCustomUserDataSalt', arx)
            self.assertIn("{'p', 'e', 'p', 'p', 'e', 'r'}", arx)
            self.assertLess(providers.index("/*precedence=*/10u"), providers.index("/*precedence=*/5u"))

    def test_every_changed_anchor_fails_closed(self):
        for index, (relative, old, _) in enumerate(overlay.patches()):
            with self.subTest(index=index), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prepare(root, overlay.patches())
                path = root / relative
                path.write_text(path.read_text().replace(old, "changed upstream\n"))
                with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                    overlay.apply(root)

    @unittest.skipUnless((PREPARED / overlay.PROVIDERS).is_file(), "no prepared engine tree")
    def test_anchors_or_edits_are_in_the_prepared_tree(self):
        for relative, old, new in overlay.patches():
            with self.subTest(old=old.splitlines()[0]):
                text = (PREPARED / relative).read_text()
                self.assertEqual(1, text.count(new) if new in text else text.count(old))

    def test_the_overlay_is_applied_compiled_and_identifies_the_engine(self):
        engine = Path(__file__).parents[1] / "engine"
        self.assertIn("apply_user_data_dir_key(source)", (engine / "overlay.py").read_text())
        self.assertIn('"Scripts/engine/user_data_dir_key_overlay.py"', (engine / "artifact.py").read_text())
        self.assertIn('"//chrome/browser/browser_process_impl.cc"', (engine / "build.py").read_text())


if __name__ == "__main__":
    unittest.main()
