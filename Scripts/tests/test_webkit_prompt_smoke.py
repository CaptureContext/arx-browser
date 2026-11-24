"""The overnight WebKit prompt phase's fixture and markers (DEV-1363)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_prompt_smoke


class WebKitPromptSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_prompt_smoke.enabled({}))
        self.assertTrue(webkit_prompt_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_asks_for_a_name_with_suggested_text(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_prompt_smoke.prepare(root)
            page = (root / webkit_prompt_smoke.PAGE).read_text()
            self.assertIn("prompt('Your name?', 'Ann')", page)
            self.assertEqual(environment, {"ARX_WEBKIT_PROMPT_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_prompt_smoke.STAGES)
        webkit_prompt_smoke.verify(stages + webkit_prompt_smoke.MARKER + "\n")
        with self.assertRaises(ValueError):
            webkit_prompt_smoke.verify(stages)


if __name__ == "__main__":
    unittest.main()
