"""The overnight WebKit translation phase's fixture and markers (DEV-1356)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_translation_smoke


class WebKitTranslationSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_translation_smoke.enabled({}))
        self.assertFalse(webkit_translation_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_translation_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_the_page_is_french_with_a_link_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_translation_smoke.prepare(root)
            page = (root / webkit_translation_smoke.PAGE).read_text(encoding="utf-8")
            self.assertIn('lang="fr"', page)
            self.assertIn("<title>Arx WebKit traduction</title>", page)
            self.assertIn('id="link" href="#reglages"', page)
            self.assertEqual(environment, {"ARX_WEBKIT_TRANSLATE_SMOKE": "1"})

    def test_verify_requires_every_stage_or_the_skip(self):
        opened = webkit_translation_smoke.OPENED + "\n"
        stages = "".join(line + "\n" for line in webkit_translation_smoke.STAGES)
        webkit_translation_smoke.verify(opened + stages + webkit_translation_smoke.MARKER + "\n")
        webkit_translation_smoke.verify(opened + webkit_translation_smoke.SKIPPED + " French to English isn't downloaded\n")
        webkit_translation_smoke.verify(webkit_translation_smoke.SKIPPED + " the ARX_TRANSLATE feature flag is off\n")
        with self.assertRaises(ValueError):
            webkit_translation_smoke.verify("")
        with self.assertRaises(ValueError):
            webkit_translation_smoke.verify(opened + stages)
        with self.assertRaises(ValueError):
            webkit_translation_smoke.verify(
                opened + stages.replace("page menu", "") + webkit_translation_smoke.MARKER + "\n"
            )


if __name__ == "__main__":
    unittest.main()
