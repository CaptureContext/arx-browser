"""DEV-870's page recording bridge: its exports ship, and its ranges and clock match the app's."""

import re
import unittest

from Scripts.engine.config import PACKAGE
from Scripts.engine.overlay import EXTRA_EXPORTS
from Scripts.engine import build


NATIVE = PACKAGE / "Native"
BRIDGE = (NATIVE / "page_recording_bridge.mm").read_text()
HEADER = (NATIVE / "page_recording_bridge.h").read_text()
SESSION = (NATIVE / "protocol_session.h").read_text()
SERVICES = PACKAGE.parent / "services/Sources/PageRecorder"
CORE = (PACKAGE.parent / "core/Sources/BrowserCore/PageRecording.swift").read_text()
EXPORTS = ["ArxEngineStartPageRecording", "ArxEngineRequestPageRecordingFrame", "ArxEngineStopPageRecording"]


def native_constant(name):
    match = re.search(rf"constexpr \w+ {name} = ([0-9.]+);", BRIDGE)
    if not match:
        raise AssertionError(f"{name} is missing from page_recording_bridge.mm")
    return float(match.group(1))


def swift_constant(name):
    match = re.search(rf"static let {name}: \w+ = ([0-9_.]+)", CORE)
    if not match:
        raise AssertionError(f"{name} is missing from BrowserCore's PageRecording.swift")
    return float(match.group(1).replace("_", ""))


class PageRecordingBridgeTests(unittest.TestCase):
    def test_every_export_is_defined_declared_and_exported(self):
        for name in EXPORTS:
            with self.subTest(name=name):
                self.assertIn(f"_{name}", EXTRA_EXPORTS)
                self.assertIn(f"{name}(", HEADER)
                definitions = re.findall(rf'^extern "C" __attribute__\(\(visibility\("default"\)\)\)\n'
                                         rf"(?:bool|void|ArxPageRecordingStartStatus) {name}\(", BRIDGE, re.M)
                self.assertEqual(len(definitions), 1, f"{name} is defined once, exported")

    def test_the_bridge_is_built_overlaid_and_checked(self):
        gn = (NATIVE / "BUILD.gn").read_text()
        for name in ["page_recording_bridge.mm", "page_recording_bridge.h", "protocol_session.h"]:
            self.assertIn(f'"{name}"', gn)
            self.assertIn(f'"{name}"', (PACKAGE.parent.parent / "Scripts/engine/overlay.py").read_text())
        self.assertIn('"page_recording_bridge.mm"', (PACKAGE.parent.parent / "Scripts/engine/build.py").read_text())
        self.assertTrue(callable(build.check_native))

    def test_the_ranges_match_browser_core(self):
        self.assertEqual(native_constant("kMaximumFramesPerSecond"), swift_constant("maximumFramesPerSecond"))
        self.assertEqual(native_constant("kMaximumFrameSide"), swift_constant("maximumFrameSide"))
        self.assertEqual(native_constant("kMaximumRecordings"), swift_constant("maximumRecordings"))

    def test_the_clock_is_the_one_the_app_installs(self):
        # The engine steps and restores the clock the app's script defines.
        self.assertIn('Symbol.for(\\"arx.recordingClock\\")', BRIDGE)
        script = (SERVICES / "PageRecordingClock.swift").read_text()
        self.assertIn('Symbol.for("arx.recordingClock")', script)
        self.assertIn("step(", script)
        self.assertIn("restore(", script)
        # Chromium's virtual time is never used: it can't be turned off again.
        self.assertNotIn("setVirtualTimePolicy", BRIDGE)

    def test_recordings_are_captures_and_end_at_shutdown(self):
        capture = (NATIVE / "capture_bridge.mm").read_text()
        self.assertIn("if (RecordsPage(contents)) return true;", capture)
        self.assertIn("StopPageRecordings();", capture)

    def test_viewports_and_recordings_share_one_session(self):
        viewport = (NATIVE / "virtual_viewport_bridge.mm").read_text()
        self.assertIn('#include "chrome/browser/arx/protocol_session.h"', viewport)
        self.assertNotIn("class ProtocolSession", viewport)
        self.assertIn("class ProtocolSession", SESSION)
        self.assertIn("SetEventHandler", SESSION)
        # Real-time frames are the screencast's, acknowledged one by one as the app asks.
        self.assertIn('"Page.startScreencast"', BRIDGE)
        self.assertIn('"Page.screencastFrameAck"', BRIDGE)
        # Deterministic frames go through the region capture, on whichever session it picks.
        self.assertIn("ArxEngineCapturePageRegion(page_", BRIDGE)


if __name__ == "__main__":
    unittest.main()
