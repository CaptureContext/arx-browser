"""DEV-1386, DEV-1385: the engine starts without the Document Picture in Picture API."""

import pathlib
import unittest

BRIDGE = pathlib.Path(__file__).resolve().parents[2] / "Packages/engine/Native/engine_bridge.mm"


class DocumentPictureInPictureTests(unittest.TestCase):
    def test_the_api_is_turned_off_at_startup(self):
        source = BRIDGE.read_text()
        self.assertIn('"--disable-blink-features="', source)
        self.assertIn('"DocumentPictureInPictureAPI"', source)


if __name__ == "__main__":
    unittest.main()
