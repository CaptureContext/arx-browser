"""The overnight WebKit permissions phase's fixture and markers (DEV-1362)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_permissions_smoke


class WebKitPermissionsSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_permissions_smoke.enabled({}))
        self.assertFalse(webkit_permissions_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_permissions_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_pages_ask_for_the_microphone_and_open_a_late_popup(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_permissions_smoke.prepare(root)
            page = (root / webkit_permissions_smoke.PAGE).read_text()
            self.assertIn("getUserMedia({ audio: true })", page)
            self.assertIn("window.open('" + webkit_permissions_smoke.POPUP + "')", page)
            self.assertIn("setTimeout(", page)
            self.assertTrue((root / webkit_permissions_smoke.POPUP).exists())
            self.assertEqual(environment, {"ARX_WEBKIT_PERMISSIONS_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_permissions_smoke.STAGES)
        webkit_permissions_smoke.verify("x\n" + stages + webkit_permissions_smoke.MARKER + "\n")
        with self.assertRaises(ValueError):
            webkit_permissions_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_permissions_smoke.verify(stages.replace("blocked\n", "\n") + webkit_permissions_smoke.MARKER + "\n")


if __name__ == "__main__":
    unittest.main()
