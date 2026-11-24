"""The overnight WebKit zoom phase's fixture and markers (DEV-1360)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_zoom_smoke


class WebKitZoomSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_zoom_smoke.enabled({}))
        self.assertFalse(webkit_zoom_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_zoom_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_writes_the_page_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_zoom_smoke.prepare(root)
            page = (root / webkit_zoom_smoke.PAGE).read_text()
            self.assertIn("<title>WebKit zoom</title>", page)
            self.assertEqual(environment, {"ARX_WEBKIT_ZOOM_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_zoom_smoke.STAGES)
        webkit_zoom_smoke.verify("x\n" + stages + "ARX_WEBKIT_ZOOM_SMOKE_SUCCESS\n")
        with self.assertRaises(ValueError):
            webkit_zoom_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_zoom_smoke.verify(stages.replace("reset", "") + "ARX_WEBKIT_ZOOM_SMOKE_SUCCESS\n")


if __name__ == "__main__":
    unittest.main()
