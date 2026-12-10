"""Symbols Arx's own code never draws (Max's rule): "gear", never "gearshape"."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# The app's own sources; Forks/ keep what upstream wrote.
SOURCES = [ROOT / "Containers", *sorted((ROOT / "Packages").glob("*/Sources"))]

GEARSHAPE = re.compile(r'"gearshape[^"]*"')

# SF Symbols has no gear form of these yet: they wait for Max's choice.
NO_GEAR_EQUIVALENT = {"\"gearshape.2\""}

# The one place an old name may stay: spaces saved with it are renamed on load.
RENAMES = ROOT / "Packages/core/Sources/BrowserCore/SpaceIcon.swift"


class SymbolTests(unittest.TestCase):
    def test_no_gearshape_in_app_sources(self):
        found = []
        for folder in SOURCES:
            for source in sorted(folder.rglob("*.swift")):
                if source == RENAMES:
                    continue
                for number, line in enumerate(source.read_text().splitlines(), start=1):
                    for name in GEARSHAPE.findall(line):
                        if name not in NO_GEAR_EQUIVALENT:
                            found.append(f"{source.relative_to(ROOT)}:{number}: {name}")
        self.assertEqual(found, [], "Use \"gear\" instead:\n" + "\n".join(found))

    def test_saved_spaces_lose_their_gearshape(self):
        text = RENAMES.read_text()
        self.assertIn('"gearshape": "gear",', text)
        self.assertIn('"gearshape.fill": "gear",', text)
        self.assertIn("self.rawValue = Self.renamed[rawValue] ?? rawValue", text)


if __name__ == "__main__":
    unittest.main()
