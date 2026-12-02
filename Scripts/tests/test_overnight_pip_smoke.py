"""The overnight PiP phases of 2 Dec 2026: the media PiP double-click issue (#6) and the PagePiP
top-edge gap issue (#7)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import overnight_pip_smoke as phases

SWIFT = Path(__file__).resolve().parents[2] / "Packages/features/Sources/AppFeature"


class OvernightPipSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(phases.enabled({}))
        self.assertFalse(phases.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(phases.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_prepare_writes_every_page_and_starts_every_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = phases.prepare(root)
            for name in phases.PAGES:
                self.assertTrue((root / name).is_file(), name)
            self.assertEqual(environment, {
                "ARX_MEDIA_PIP_DOUBLE_CLICK_SMOKE": "1",
                "ARX_PAGE_PICTURE_TOP_EDGE_SMOKE": "1",
            })
            with self.assertRaises(FileExistsError):
                phases.prepare(root)

    def test_the_top_edge_page_has_the_title_the_swift_phase_waits_for(self):
        self.assertIn("<title>Arx PiP top edge</title>", phases.PAGE_PICTURE_TOP_EDGE)
        self.assertIn('title: "Arx PiP top edge"', (SWIFT / "PagePictureTopEdgeSmoke.swift").read_text())

    def test_every_stage_is_printed_by_its_swift_phase(self):
        sources = {
            "media-pip-double-click": (SWIFT / "AutomaticPictureInPictureSmoke.swift").read_text(),
            "page-picture-top-edge": (SWIFT / "PagePictureTopEdgeSmoke.swift").read_text(),
        }
        wiring = (SWIFT / "BrowserWindow+RuntimeValidation.swift").read_text()
        self.assertIn('environment["ARX_PAGE_PICTURE_TOP_EDGE_SMOKE"] == "1"', wiring)
        self.assertIn(
            'private static let doubleClickEnvironment: String = "ARX_MEDIA_PIP_DOUBLE_CLICK_SMOKE"',
            sources["media-pip-double-click"],
        )
        for name, phase in phases.PHASES.items():
            prefix = phase["marker"].removesuffix("_SUCCESS")
            self.assertEqual(prefix, phase["environment"])
            source = sources[name]
            self.assertIn('print("\\(marker)_SUCCESS")', source)
            for stage in phase["stages"]:
                self.assertIn('print("\\(marker) ' + stage.removeprefix(prefix + " ") + '")', source)

    def test_verify_wants_every_stage_in_order(self):
        lines = []
        for phase in phases.PHASES.values():
            lines += list(phase["stages"]) + [phase["marker"]]
        phases.verify("\n".join(lines) + "\n")
        with self.assertRaises(ValueError):
            phases.verify("\n".join(lines[1:]) + "\n")
        with self.assertRaises(ValueError):
            phases.verify("\n".join(reversed(lines)) + "\n")


if __name__ == "__main__":
    unittest.main()
