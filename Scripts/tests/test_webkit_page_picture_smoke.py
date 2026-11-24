"""The overnight WebKit Page PiP phase's fixture and markers (DEV-1182)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_page_picture_smoke


class WebKitPagePictureSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_page_picture_smoke.enabled({}))
        self.assertFalse(webkit_page_picture_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_page_picture_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_reports_its_load_and_count_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_page_picture_smoke.prepare(root)
            page = (root / webkit_page_picture_smoke.PAGE).read_text()
            self.assertIn("<title>WebKit Page PiP</title>", page)
            self.assertIn("window.arxLoad", page)
            self.assertIn("window.arxCount", page)
            self.assertIn("id=\"count\"", page)
            self.assertEqual(environment, {"ARX_WEBKIT_PAGE_PICTURE_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_page_picture_smoke.STAGES)
        webkit_page_picture_smoke.verify("x\n" + stages + "ARX_WEBKIT_PAGE_PICTURE_SMOKE_SUCCESS\n")
        with self.assertRaises(ValueError):
            webkit_page_picture_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_page_picture_smoke.verify(
                stages.replace("returned", "") + "ARX_WEBKIT_PAGE_PICTURE_SMOKE_SUCCESS\n"
            )


if __name__ == "__main__":
    unittest.main()
