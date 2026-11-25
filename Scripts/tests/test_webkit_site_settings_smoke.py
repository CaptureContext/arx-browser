"""The overnight WebKit site settings phase's fixture and markers."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_site_settings_smoke


class WebKitSiteSettingsSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_site_settings_smoke.enabled({}))
        self.assertFalse(webkit_site_settings_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_site_settings_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_asks_for_location_notifications_and_the_clipboard(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_site_settings_smoke.prepare(root)
            page = (root / webkit_site_settings_smoke.PAGE).read_text()
            self.assertIn("navigator.geolocation.getCurrentPosition(", page)
            self.assertIn("Notification.requestPermission()", page)
            self.assertIn("new Notification('WebKit site settings'", page)
            self.assertIn("navigator.clipboard.readText()", page)
            self.assertEqual(environment, {"ARX_WEBKIT_SITE_SETTINGS_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_site_settings_smoke.STAGES)
        webkit_site_settings_smoke.verify("x\n" + stages + webkit_site_settings_smoke.MARKER + "\n")
        with self.assertRaises(ValueError):
            webkit_site_settings_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_site_settings_smoke.verify(
                stages.replace("clipboard blocked\n", "\n") + webkit_site_settings_smoke.MARKER + "\n"
            )


if __name__ == "__main__":
    unittest.main()
