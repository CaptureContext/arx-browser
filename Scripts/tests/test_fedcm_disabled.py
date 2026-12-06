"""DEV-1457: the engine starts without FedCM, so identity providers use their pop-up.

FedCM's account chooser is Chrome browser UI that needs a Chrome tab. An Arx page has none, so
upstream left every FedCM request pending and Google's "Sign in with Google" button did nothing.
"""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
BRIDGE = ROOT / "Packages/engine/Native/engine_bridge.mm"
SMOKE = ROOT / "Scripts/headless_smoke.py"


def disabled_blink_features(source):
    """Every feature the bridge passes in --disable-blink-features= calls."""
    calls = re.findall(r'AppendFeatures\(arguments,\s*"--disable-blink-features=",\s*((?:"[^"]*"\s*)+)\)', source)
    features = set()
    for call in calls:
        joined = "".join(re.findall(r'"([^"]*)"', call))
        features.update(name for name in joined.split(",") if name)
    return features


class FedCmTests(unittest.TestCase):
    def test_the_api_is_turned_off_at_startup(self):
        self.assertIn("FedCm", disabled_blink_features(BRIDGE.read_text()))

    def test_document_picture_in_picture_stays_off(self):
        self.assertIn("DocumentPictureInPictureAPI", disabled_blink_features(BRIDGE.read_text()))

    def test_the_headless_smoke_expects_no_fedcm_prompt(self):
        source = SMOKE.read_text()
        self.assertNotIn('("fedcm", "federatedSignIn")', source)
        self.assertIn("def fedcm_unavailable(", source)


if __name__ == "__main__":
    unittest.main()
