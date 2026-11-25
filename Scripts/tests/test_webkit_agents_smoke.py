"""The overnight WebKit agents phase's fixture and markers (DEV-1373)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.core import webkit_agents_smoke


class WebKitAgentsSmokeTests(unittest.TestCase):
    def test_runs_only_overnight(self):
        self.assertFalse(webkit_agents_smoke.enabled({}))
        self.assertFalse(webkit_agents_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "0"}))
        self.assertTrue(webkit_agents_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))

    def test_page_has_the_controls_the_phase_uses(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = webkit_agents_smoke.prepare(root)
            page = (root / webkit_agents_smoke.PAGE).read_text()
            self.assertIn("<title>WebKit agents</title>", page)
            self.assertIn('aria-label="Count"', page)
            self.assertIn('aria-label="Query"', page)
            self.assertIn('type="password"', page)
            self.assertEqual(environment, {"ARX_WEBKIT_AGENTS_SMOKE": "1"})

    def test_verify_requires_every_stage(self):
        stages = "".join(line + "\n" for line in webkit_agents_smoke.STAGES)
        webkit_agents_smoke.verify("x\n" + stages + "ARX_WEBKIT_AGENTS_SMOKE_SUCCESS\n")
        with self.assertRaises(ValueError):
            webkit_agents_smoke.verify(stages)
        with self.assertRaises(ValueError):
            webkit_agents_smoke.verify(stages.replace("acted", "") + "ARX_WEBKIT_AGENTS_SMOKE_SUCCESS\n")


if __name__ == "__main__":
    unittest.main()
