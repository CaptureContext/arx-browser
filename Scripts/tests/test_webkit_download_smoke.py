"""The overnight WebKit download phase's fixture and markers (DEV-1357)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_download_smoke


class WebKitDownloadSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_download_smoke.enabled({}))
        self.assertFalse(webkit_download_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_download_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_prepare_writes_the_listed_page_and_sets_the_phase(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_download_smoke.prepare(root)
            self.assertIn("WebKit download", (root / webkit_download_smoke.PAGE).read_text())
            self.assertEqual(environment, {"ARX_WEBKIT_DOWNLOAD_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_download_smoke.STAGES)
        webkit_download_smoke.verify("x\n" + stages + webkit_download_smoke.MARKER + "\n")
        with self.assertRaises(ValueError):
            webkit_download_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_download_smoke.verify(stages.replace("paused", "") + webkit_download_smoke.MARKER + "\n")


if __name__ == "__main__":
    unittest.main()
