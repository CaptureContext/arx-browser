"""The overnight WebKit full-screen phase's fixture and markers (#3, #4)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_full_screen_smoke


class WebKitFullScreenSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_full_screen_smoke.enabled({}))
        self.assertFalse(webkit_full_screen_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_full_screen_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_asks_for_full_screen_on_start_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_full_screen_smoke.prepare(root)
            page = (root / webkit_full_screen_smoke.PAGE).read_text()
            self.assertIn("<title>WebKit Full Screen</title>", page)
            self.assertIn("window.arxLoad", page)
            self.assertIn("window.arxRequests", page)
            self.assertIn("id=\"start\"", page)
            self.assertIn("id=\"player\"", page)
            self.assertIn("requestFullscreen()", page)
            self.assertEqual(environment, {"ARX_WEBKIT_FULL_SCREEN_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_full_screen_smoke.STAGES)
        webkit_full_screen_smoke.verify("x\n" + stages + "ARX_WEBKIT_FULL_SCREEN_SMOKE_SUCCESS\n")
        with self.assertRaises(ValueError):
            webkit_full_screen_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_full_screen_smoke.verify(
                stages.replace("escape returned", "") + "ARX_WEBKIT_FULL_SCREEN_SMOKE_SUCCESS\n"
            )


if __name__ == "__main__":
    unittest.main()
