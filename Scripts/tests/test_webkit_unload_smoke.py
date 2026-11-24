"""The overnight WebKit unload phase's fixture and markers (DEV-1361)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_unload_smoke


class WebKitUnloadSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_unload_smoke.enabled({}))
        self.assertFalse(webkit_unload_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_unload_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_the_page_cancels_while_its_text_area_holds_text(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_unload_smoke.prepare(root)
            page = (root / webkit_unload_smoke.PAGE).read_text(encoding="utf-8")
            self.assertIn("<title>Arx WebKit unload</title>", page)
            self.assertIn('<textarea id="area">', page)
            self.assertIn("addEventListener('beforeunload'", page)
            self.assertIn("event.preventDefault()", page)
            self.assertTrue((root / webkit_unload_smoke.NEXT_PAGE).exists())
            self.assertEqual(environment, {"ARX_WEBKIT_UNLOAD_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_unload_smoke.STAGES)
        webkit_unload_smoke.verify(stages + webkit_unload_smoke.MARKER + "\n")
        with self.assertRaises(ValueError):
            webkit_unload_smoke.verify("")
        with self.assertRaises(ValueError):
            webkit_unload_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_unload_smoke.verify(stages.replace("close kept\n", "") + webkit_unload_smoke.MARKER + "\n")


if __name__ == "__main__":
    unittest.main()
