"""The overnight WebKit find phase's fixture and markers (DEV-1358)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_find_smoke


class WebKitFindSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_find_smoke.enabled({}))
        self.assertFalse(webkit_find_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_find_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_has_four_counted_matches_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_find_smoke.prepare(root)
            page = (root / webkit_find_smoke.PAGE).read_text()
            self.assertEqual(page.lower().count("kiwi"), 5)
            self.assertIn("<p hidden>A hidden kiwi.</p>", page)
            self.assertIn("attachShadow({ mode: 'open' })", page)
            self.assertIn("<iframe srcdoc=", page)
            self.assertEqual(environment, {"ARX_WEBKIT_FIND_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_find_smoke.STAGES)
        webkit_find_smoke.verify("x\n" + stages + "ARX_WEBKIT_FIND_SMOKE_SUCCESS\n")
        with self.assertRaises(ValueError):
            webkit_find_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_find_smoke.verify(stages.replace("stepped", "") + "ARX_WEBKIT_FIND_SMOKE_SUCCESS\n")


if __name__ == "__main__":
    unittest.main()
