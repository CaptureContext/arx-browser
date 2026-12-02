"""The overnight hand-check phases' fixtures and markers (DEV-1341, DEV-1343, DEV-1345, DEV-1348,
the sidebar changes on DEV-1355, and the space transitions, DEV-1433)."""

from pathlib import Path
import re
import tempfile
import unittest

from Scripts.core import overnight_hand_check_smoke as phases

SWIFT = Path(__file__).resolve().parents[2] / "Packages/features/Sources/AppFeature"


def complete_output():
    lines = []
    for phase in phases.PHASES.values():
        lines += list(phase["stages"]) + [phase["marker"]]
    return "".join(line + "\n" for line in lines)


class OvernightHandCheckSmokeTests(unittest.TestCase):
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
                "ARX_UNDO_KEY_SMOKE": "1",
                "ARX_COMMAND_BAR_FILL_SMOKE": "1",
                "ARX_SIDEBAR_REVEAL_SMOKE": "1",
                "ARX_PAGE_PICTURE_CLOSE_SMOKE": "1",
                "ARX_LAUNCHER_DRAG_SMOKE": "1",
                "ARX_SPACE_TRANSITION_SMOKE": "1",
            })
            # Exclusive creation: each runner root is prepared once.
            with self.assertRaises(FileExistsError):
                phases.prepare(root)

    def test_undo_page_takes_command_z_only_in_the_editor(self):
        page = phases.UNDO_KEY
        self.assertIn('<div id="editor" contenteditable="true">', page)
        self.assertIn('<textarea id="field">', page)
        self.assertIn("if (phase === 'editor') {", page)
        self.assertIn("event.preventDefault(); undo += 1;", page)
        self.assertIn("event.inputType === 'historyUndo'", page)
        self.assertIn("element.focus();", page)
        # The Swift phase waits for these titles.
        self.assertIn("'Arx Undo Key ' + phase + ':text=' + text() + ':undo=' + undo + ':native=' + native", page)

    def test_page_picture_close_page_asks_only_while_it_holds_text(self):
        page = phases.PAGE_PICTURE_CLOSE
        self.assertIn("if (kind === 'asks') {", page)
        self.assertIn("if (area.value) { event.preventDefault(); event.returnValue = ''; }", page)
        self.assertIn("document.title = 'Arx PiP close ' + kind + ' typed';", page)

    def test_titles_match_the_swift_phases(self):
        for page, title in (
            (phases.COMMAND_BAR_FILL, "Arx command fill kumquat"),
            (phases.SIDEBAR_REVEAL, "Arx sidebar reveal"),
            (phases.LAUNCHER_DRAG, "Arx launcher drag"),
        ):
            self.assertIn(f"<title>{title}</title>", page)
        # The space transition phase waits for each page's title by its `space`.
        self.assertIn("document.title = 'Arx space transition ' + space;", phases.SPACE_TRANSITION)

    def test_every_marker_is_printed_by_its_swift_phase(self):
        sources = "".join(path.read_text() for path in SWIFT.glob("*Smoke.swift"))
        for phase in phases.PHASES.values():
            prefix = phase["marker"].removesuffix("_SUCCESS")
            self.assertIn(f'private static let marker: String = "{prefix}"', sources)
            wiring = (SWIFT / "BrowserWindow+RuntimeValidation.swift").read_text()
            self.assertIn(f'environment["{phase["environment"]}"] == "1"', wiring)
            for stage in phase["stages"]:
                suffix = stage.removeprefix(prefix + " ")
                # The space transition phase prints one stage per style, the style's name first.
                style, _, rest = suffix.partition(" ")
                self.assertTrue(
                    re.search(r'print\("\\\(marker\) ' + re.escape(suffix) + r'"\)', sources)
                    or suffix.startswith("dragged by ")
                    or (
                        style in ("scroll", "lightweight", "magnetic")
                        and re.search(r'print\("\\\(marker\) \\\(style\.rawValue\) ' + re.escape(rest) + r'"\)', sources)
                    ),
                    stage,
                )

    def test_verify_requires_every_stage_in_order(self):
        output = complete_output()
        phases.verify("before\n" + output + "after\n")
        with self.assertRaises(ValueError):
            phases.verify("")
        last = phases.PHASES["launcher-drag"]
        with self.assertRaises(ValueError):
            phases.verify(output.replace(last["stages"][2] + "\n", ""))
        with self.assertRaises(ValueError):
            phases.verify(output.replace(last["marker"] + "\n", ""))
        undo = phases.PHASES["undo-key"]
        swapped = output.replace(
            undo["stages"][0] + "\n" + undo["stages"][1] + "\n",
            undo["stages"][1] + "\n" + undo["stages"][0] + "\n",
        )
        with self.assertRaises(ValueError):
            phases.verify(swapped)


if __name__ == "__main__":
    unittest.main()
