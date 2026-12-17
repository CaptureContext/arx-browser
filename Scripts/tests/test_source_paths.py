"""make source-paths-check and the release build's scrub: no shipped binary names the build Mac's folders (DEV-1559)."""

import io
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from Scripts import release, source_paths


HOME = "/Users/builder"
ROOT = HOME + "/Developer/Projects/arx-browser"


def binary(path, *strings, magic=b"\xcf\xfa\xed\xfe"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(magic + b"\0".join(value.encode() for value in ["padding", *strings]) + b"\0")
    path.chmod(0o755)
    return path


def app(directory, *strings, helper_strings=()):
    root = Path(directory) / "Arx.app"
    binary(root / "Contents/MacOS/Arx", *strings)
    binary(root / "Contents/Helpers/ArxMCP", *helper_strings)
    (root / "Contents/Resources").mkdir(parents=True)
    (root / "Contents/Resources/notes.txt").write_text(ROOT + "/README.md")
    return root


class LeakTests(unittest.TestCase):
    def test_home_folders_and_volumes_are_leaks(self):
        data = (
            f"\0{ROOT}/Packages/features/Sources/A.swift\0/Volumes/T7/arx/B.swift\0"
            "x/Users/nobody/C.swift\0"
        ).encode()
        self.assertEqual(source_paths.leaks_in(data), [
            f"{ROOT}/Packages/features/Sources/A.swift", "/Volumes/T7/arx/B.swift",
        ])

    def test_macos_layout_is_not_a_leak(self):
        data = (
            b"\0/Users/\0/System/Volumes/Data\0(subpath \"/System/Volumes/Preboot/Cryptexes/OS\")\0"
            b"/Users/Shared/Arx\0~/Users/x\0"
        )
        self.assertEqual(source_paths.leaks_in(data), [])

    def test_redact_drops_the_user_and_volume_names(self):
        self.assertEqual(source_paths.redact(ROOT + "/A.swift"), "/Users/…/Developer/Projects/arx-browser/A.swift")
        self.assertEqual(source_paths.redact("/Volumes/T7/B.swift"), "/Volumes/…/B.swift")


class ScrubTests(unittest.TestCase):
    def test_neutral_paths_keep_the_length(self):
        for length in range(1, 12):
            value = source_paths.neutral(length)
            self.assertEqual(len(value), length)
            self.assertEqual(set(value) - {".", "/"}, set())

    def test_the_checkout_goes_before_the_home_folder(self):
        folders = source_paths.prefixes(ROOT, HOME)
        self.assertLess(folders.index(ROOT), folders.index(HOME))

    def test_scrub_keeps_lengths_and_relative_paths(self):
        original = f"\0{ROOT}/Packages/A.swift\0{HOME}/Library/B.swift\0{HOME}x/C\0".encode()
        scrubbed, count = source_paths.scrub_bytes(original, [ROOT, HOME])
        self.assertEqual(count, 2)
        self.assertEqual(len(scrubbed), len(original))
        self.assertEqual(source_paths.leaks_in(scrubbed), [f"{HOME}x/C"])
        first = scrubbed.split(b"\0")[1].decode()
        self.assertTrue(first.endswith("/Packages/A.swift"))
        self.assertEqual(os.path.normpath(first), "Packages/A.swift")

    def test_scrub_rewrites_only_machos_and_keeps_them_executable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = app(directory, f"{ROOT}/Packages/A.swift", "clean", helper_strings=(f"{ROOT}/Sources/B.swift",))
            changed = source_paths.scrub(root, [ROOT, HOME])
            self.assertEqual({path.name: count for path, count in changed.items()}, {"Arx": 1, "ArxMCP": 1})
            self.assertTrue(os.access(root / "Contents/Helpers/ArxMCP", os.X_OK))
            self.assertEqual((root / "Contents/Resources/notes.txt").read_text(), ROOT + "/README.md")
            self.assertEqual(source_paths.find(root), [])


class CheckTests(unittest.TestCase):
    def test_check_fails_with_counts_and_no_user_name(self):
        with tempfile.TemporaryDirectory() as directory:
            root = app(directory, f"{ROOT}/A.swift", f"{ROOT}/B.swift", helper_strings=("/Volumes/T7/C.swift",))
            with self.assertRaises(ValueError) as failure:
                source_paths.check(root)
        message = str(failure.exception)
        self.assertIn("3 build-machine paths in 2 of 2 binaries", message)
        self.assertIn("Contents/MacOS/Arx", message)
        self.assertNotIn("builder", message)
        self.assertNotIn("T7", message)

    def test_check_passes_a_clean_app_and_a_single_binary(self):
        with tempfile.TemporaryDirectory() as directory, patch("sys.stdout", new_callable=io.StringIO) as output:
            root = app(directory, "/System/Volumes/Data")
            source_paths.check(root)
            source_paths.check(root / "Contents/Helpers/ArxMCP")
        self.assertIn("no build-machine paths in 2 binaries", output.getvalue())

    def test_check_refuses_a_folder_without_binaries(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(ValueError):
                source_paths.check(Path(directory))

    def test_prepare_scrubs_then_checks(self):
        with tempfile.TemporaryDirectory() as directory, patch("sys.stdout", new_callable=io.StringIO):
            root = app(directory, f"{ROOT}/A.swift", helper_strings=("/Volumes/T7/C.swift",))
            with patch.object(source_paths, "prefixes", return_value=[ROOT, HOME]):
                with self.assertRaises(ValueError) as failure:
                    source_paths.prepare(root)
        self.assertIn("1 build-machine paths in 1 of 2 binaries", str(failure.exception))


class ReleaseTests(unittest.TestCase):
    def test_release_builds_remap_debug_paths_for_swift_and_clang(self):
        settings = release.prefix_map_settings(Path(ROOT))
        self.assertEqual(settings, [
            f'OTHER_SWIFT_FLAGS=$(inherited) -file-prefix-map "{ROOT}=."',
            f'OTHER_CFLAGS=$(inherited) "-ffile-prefix-map={ROOT}=."',
        ])

    def test_the_release_build_scrubs_the_staged_app(self):
        destination = Path("/tmp/staged/Arx.app")
        with patch.object(release, "_build_app", return_value=Path("/tmp/Arx.app")), \
                patch.object(release, "stage"), patch.object(release, "keep_dsym"), \
                patch.object(release, "report_size"), \
                patch.object(release.source_paths, "prepare") as prepare, \
                patch.object(release.versioning, "build_number", return_value="41"), \
                patch.object(release.versioning, "marketing_version", return_value="0.1.0"), \
                patch("sys.stdout", new_callable=io.StringIO):
            release.build(bump=False, destination=destination)
        prepare.assert_called_once_with(destination)

    def test_helper_dsyms_are_archived_apart(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("Arx.app.dSYM", "ArxMCP.dSYM", "ArxFairPlay.app.dSYM"):
                (root / "DerivedData" / name / "Contents/Resources/DWARF").mkdir(parents=True)
            with patch.object(release, "DSYMS", root / "dSYMs"), patch("sys.stdout", new_callable=io.StringIO):
                release.keep_dsym(root / "DerivedData/Arx.app", "0.1.0", "41")
            names = sorted(path.name for path in (root / "dSYMs").iterdir())
        architecture = release.ARCHITECTURE
        self.assertEqual(names, [
            f"Arx-0.1.0-41-{architecture}-ArxFairPlay.dSYM.zip",
            f"Arx-0.1.0-41-{architecture}-ArxMCP.dSYM.zip",
            f"Arx-0.1.0-41-{architecture}.dSYM.zip",
        ])


if __name__ == "__main__":
    unittest.main()
