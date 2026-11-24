"""The quit timing script's options, signpost reading and report, without launching Arx (DEV-1359)."""

import json
import unittest

from Scripts import quit_timing
from Scripts.core import process_metrics


def run(index, **values):
    answer = {"run": index, "windows_gone_ms": 900.0, "deactivated_ms": 950.0, "exited_ms": 1800.0,
              "helpers_gone_ms": 1900.0, "helpers": 12, "helpers_left": 0}
    answer.update(values)
    return answer


class OptionTests(unittest.TestCase):
    def test_defaults(self):
        options = quit_timing.parse([])
        self.assertEqual((options.restored, options.live, options.runs), (50, 10, 3))
        self.assertIsNone(options.app)
        self.assertIsNone(options.ref)

    def test_app_and_ref_exclude_each_other(self):
        with self.assertRaises(SystemExit):
            quit_timing.parse(["--app", "/Applications/Arx.app", "--ref", "HEAD"])


class SignpostTests(unittest.TestCase):
    def test_offsets_are_milliseconds_after_the_request_for_this_process_only(self):
        requested = 100.0
        ticks = 1 / process_metrics.TICKS_TO_SECONDS

        def line(pid, name, kind, seconds):
            return json.dumps({"processID": pid, "signpostName": name, "signpostType": kind,
                               "machTimestamp": int(seconds * ticks)})

        signposts = quit_timing.Signposts()
        signposts.lines = [
            line(7, "WindowsHidden", "event", 100.020),
            line(8, "WindowsHidden", "event", 100.001),  # another process
            line(7, "Flushing", "begin", 100.021),  # only the end counts
            line(7, "Flushing", "end", 100.050),
            line(7, "Exit", "event", 101.0),
            "not json",
        ]
        offsets = signposts.offsets(7, requested)
        self.assertAlmostEqual(offsets["windows_hidden"], 20, delta=0.5)
        self.assertAlmostEqual(offsets["flushed"], 50, delta=0.5)
        self.assertAlmostEqual(offsets["exit"], 1000, delta=0.5)
        self.assertNotIn("decided", offsets)


class ReportTests(unittest.TestCase):
    def test_an_old_build_shows_only_the_watchers_columns(self):
        results = {"options": {"restored": 50, "live": 10}, "commit": "fc3efb2", "runs": [run(1), run(2)]}
        table = quit_timing.render(results)
        self.assertIn("| windows gone | deactivated | exit | helpers gone |", table)
        self.assertNotIn("WindowsHidden", table)
        self.assertIn("| median | 900 | 950 | 1800 | 1900 |", table)

    def test_signposts_add_their_columns(self):
        results = {"options": {}, "runs": [run(1, windows_hidden=15.0, exit=1700.0)]}
        table = quit_timing.render(results)
        self.assertIn("WindowsHidden", table)
        self.assertIn("Exit", table)

    def test_compare_shows_the_change_of_each_median(self):
        before = {"runs": [run(1, windows_gone_ms=3000.0, exited_ms=3100.0)]}
        after = {"runs": [run(1, windows_gone_ms=40.0, exited_ms=1500.0, windows_hidden=20.0)]}
        table = quit_timing.compare(before, after)
        self.assertIn("| windows gone | 3000 | 40 | -2960 |", table)
        self.assertIn("| exit | 3100 | 1500 | -1600 |", table)
        self.assertIn("| WindowsHidden | – | 20 | – |", table)

    def test_a_failed_run_is_shown(self):
        results = {"options": {}, "runs": [{"run": 1, "error": "the start page never reported ready"}]}
        self.assertIn("failed: the start page never reported ready", quit_timing.render(results))


if __name__ == "__main__":
    unittest.main()
