"""The overnight WebKit Reader and Dark pages phase's fixture and markers (DEV-1369)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_reading_smoke


class WebKitReadingSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_reading_smoke.enabled({}))
        self.assertFalse(webkit_reading_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_reading_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_is_an_article_that_counts_its_loads(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_reading_smoke.prepare(root)
            page = (root / webkit_reading_smoke.PAGE).read_text()
            self.assertIn("<title>The keeper</title>", page)
            self.assertEqual(page.count("lighthouse keeper climbed"), 8)
            self.assertIn("window.loads", page)
            self.assertEqual(environment, {"ARX_WEBKIT_READING_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_reading_smoke.STAGES)
        webkit_reading_smoke.verify("x\n" + stages + webkit_reading_smoke.MARKER + "\n")
        with self.assertRaises(ValueError):
            webkit_reading_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_reading_smoke.verify(stages.replace("darkened", "") + webkit_reading_smoke.MARKER + "\n")


if __name__ == "__main__":
    unittest.main()
