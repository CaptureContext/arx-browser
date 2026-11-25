"""The overnight WebKit Hide Element phase's fixture and markers (DEV-1019)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_hide_element_smoke


class WebKitHideElementSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_hide_element_smoke.enabled({}))
        self.assertFalse(webkit_hide_element_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_hide_element_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_writes_the_page_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_hide_element_smoke.prepare(root)
            page = (root / webkit_hide_element_smoke.PAGE).read_text()
            self.assertIn("<title>WebKit hide element</title>", page)
            self.assertIn("arx-banner", page)
            self.assertEqual(environment, {"ARX_WEBKIT_HIDE_ELEMENT_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_hide_element_smoke.STAGES)
        webkit_hide_element_smoke.verify("x\n" + stages + "ARX_WEBKIT_HIDE_ELEMENT_SMOKE_SUCCESS\n")
        with self.assertRaises(ValueError):
            webkit_hide_element_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_hide_element_smoke.verify(
                stages.replace("hidden after reload", "") + "ARX_WEBKIT_HIDE_ELEMENT_SMOKE_SUCCESS\n"
            )


if __name__ == "__main__":
    unittest.main()
