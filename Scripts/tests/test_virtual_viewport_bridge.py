"""DEV-866's virtual viewport bridge: its exports ship, and its ranges match BrowserCore's."""

import re
import unittest

from Scripts.engine.config import PACKAGE
from Scripts.engine.overlay import EXTRA_EXPORTS
from Scripts.engine import build


NATIVE = PACKAGE / "Native"
BRIDGE = (NATIVE / "virtual_viewport_bridge.mm").read_text()
HEADER = (NATIVE / "virtual_viewport_bridge.h").read_text()
SWIFT = (PACKAGE.parent / "core/Sources/BrowserCore/PageViewport.swift").read_text()
EXPORTS = ["ArxEngineSetVirtualViewport", "ArxEngineGetVirtualViewport",
           "ArxEngineCapturePageRegion", "ArxEngineCancelPageRegionCapture"]


def native_constant(name):
    match = re.search(rf"constexpr \w+ {name} = ([0-9.]+);", BRIDGE)
    if not match:
        raise AssertionError(f"{name} is missing from virtual_viewport_bridge.mm")
    return float(match.group(1))


def swift_number(text):
    return float(text.replace("_", ""))


class VirtualViewportBridgeTests(unittest.TestCase):
    def test_every_export_is_defined_declared_and_exported(self):
        for name in EXPORTS:
            with self.subTest(name=name):
                self.assertIn(f"_{name}", EXTRA_EXPORTS)
                self.assertIn(f"{name}(", HEADER)
                definitions = re.findall(rf'^extern "C" __attribute__\(\(visibility\("default"\)\)\)\n'
                                         rf"(?:bool|void|ArxVirtualViewportStatus) {name}\(", BRIDGE, re.M)
                self.assertEqual(len(definitions), 1, f"{name} is defined once, exported")

    def test_the_bridge_is_built_and_checked(self):
        gn = (NATIVE / "BUILD.gn").read_text()
        self.assertIn('"virtual_viewport_bridge.mm"', gn)
        self.assertIn('"virtual_viewport_bridge.h"', gn)
        self.assertIn('"virtual_viewport_bridge.mm"', (PACKAGE.parent.parent / "Scripts/engine/build.py").read_text())
        self.assertTrue(callable(build.check_native))

    def test_the_ranges_match_page_viewport(self):
        sides = re.search(r"static let sides: ClosedRange<Int> = ([0-9_]+)\.\.\.([0-9_]+)", SWIFT)
        scales = re.search(r"static let scales: ClosedRange<Double> = ([0-9_.]+)\.\.\.([0-9_.]+)", SWIFT)
        side = re.search(r"static let maximumPhysicalSide: Int = ([0-9_]+)", SWIFT)
        profile = re.search(r"static let maximumPerProfile: Int = ([0-9_]+)", SWIFT)
        self.assertEqual(native_constant("kMinimumSide"), swift_number(sides.group(1)))
        self.assertEqual(native_constant("kMaximumSide"), swift_number(sides.group(2)))
        self.assertEqual(native_constant("kMinimumScale"), swift_number(scales.group(1)))
        self.assertEqual(native_constant("kMaximumScale"), swift_number(scales.group(2)))
        self.assertEqual(native_constant("kMaximumDimension"), swift_number(side.group(1)))
        self.assertEqual(native_constant("kMaximumPerProfile"), swift_number(profile.group(1)))

    def test_captures_and_shutdown_know_the_bridge(self):
        capture = (NATIVE / "capture_bridge.mm").read_text()
        # DEV-1125: a region capture is Arx's own capture of the page.
        self.assertIn("if (CapturesPageRegion(contents)) return true;", capture)
        self.assertIn("StopVirtualViewports();", capture)
        # The whole page would reset a viewport's emulation after its screenshot.
        whole = (NATIVE / "page_capture_bridge.mm").read_text()
        self.assertIn("arx::HasVirtualViewport(contents)", whole)

    def test_a_viewport_page_captures_through_its_own_session(self):
        # Chromium's screenshot restores the emulation of the session that asks for it.
        self.assertIn("session = viewport->session();", BRIDGE)
        self.assertIn("IncrementCapturerCount(", BRIDGE)
        self.assertIn("/*stay_hidden=*/!params.treat_as_visible", BRIDGE)
        self.assertIn('"Emulation.setDeviceMetricsOverride"', BRIDGE)
        self.assertIn('"captureBeyondViewport", true', BRIDGE)
        # It holds the engine's one capture slot.
        self.assertIn("const capture::Lease physical_slot_;", BRIDGE)


if __name__ == "__main__":
    unittest.main()
