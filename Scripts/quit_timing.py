"""`make quit-timing`: how long Arx takes to quit, as a person sees it and phase by phase (DEV-1359).

Arx starts windowed on fresh throwaway storage under `~/Library/Caches/arx-benchmark/`, its one
space holding `--restored` restored tabs (loopback fixture pages from `core/benchmark_fixture.py`,
not loaded until selected), and `--live` more tabs are opened with ⌘T through the benchmark driver
so they have live renderers. After `--settle` seconds the watcher (`quit_watcher.swift`, built
here with `swiftc`) sends the process, by PID, the quit Apple event ⌘Q's quit sends once the
Quit warning has agreed, and times from outside the app:

  - windows gone: none of the process's windows is on screen any more;
  - deactivated: another app is the active one;
  - exit: the process ended;
  - helpers gone: every child process it had (renderers, GPU, network, the FairPlay helper)
    ended too.

Arx's own `Quit` signposts (subsystem `dev.capturecontext.arx`), read with `log stream`, split
the time into phases: `Decided` (pages agreed), `WindowsHidden`, the `Flushing` and `ClosingPages`
intervals, `EngineQuitRequested`, `EngineStopping` (Chromium's teardown starts), `EngineStopped`,
the `WaitingForHelpers` interval and `Exit`. A build from before DEV-1359 has none, so its rows
show only the watcher's columns. Every time is milliseconds after the quit request.

It needs the screen and nobody at the Mac: the live tabs are opened with keys, and the window
must be in front.

Options (`make quit-timing ARGS='…'`):
  --app PATH          measure this Arx.app instead of building one
  --ref REF           build REF in a detached worktree under build/sidebar-scroll/ and measure that
  --configuration C   build configuration when building (default Release)
  --restored N        restored tabs in the space (default 50)
  --live N            tabs opened with live pages (default 10)
  --runs N            quits to time (default 3)
  --settle S          seconds after the last tab opens before the quit (default 5)
  --warmup S          seconds the new profile's first launch runs before the runs (default 20)
  --output DIR        where results go (default build/quit-timing/<UTC time>)
  --keep              keep the throwaway profile
  --compare A B       print two results.json files side by side and exit
"""

import argparse
import hashlib
import json
import os
import selectors
import shutil
import signal
import statistics
import subprocess
import tempfile
import threading
import time
from datetime import datetime, timezone
from pathlib import Path

from .core.paths import ROOT

WATCHER_SOURCE = Path(__file__).with_name("quit_watcher.swift")
BUILD = ROOT / "build/quit-timing"
PROFILES = Path.home() / "Library/Caches/arx-benchmark"  # Not /private/tmp: Arx canonicalizes it to /tmp.
PREDICATE = 'subsystem == "dev.capturecontext.arx" AND category == "Quit"'

# Watcher columns, then signposts: (column, signpost name, signpost type).
WATCHED = ("windows_gone_ms", "deactivated_ms", "exited_ms", "helpers_gone_ms")
MARKS = (
    ("decided", "Decided", "event"),
    ("windows_hidden", "WindowsHidden", "event"),
    ("flushed", "Flushing", "end"),
    ("pages_closed", "ClosingPages", "end"),
    ("engine_quit_requested", "EngineQuitRequested", "event"),
    ("engine_stopping", "EngineStopping", "event"),
    ("engine_stopped", "EngineStopped", "event"),
    ("helpers_waited", "WaitingForHelpers", "end"),
    ("exit", "Exit", "event"),
)
TITLES = {
    "windows_gone_ms": "windows gone", "deactivated_ms": "deactivated", "exited_ms": "exit",
    "helpers_gone_ms": "helpers gone", "decided": "Decided", "windows_hidden": "WindowsHidden",
    "flushed": "Flushing done", "pages_closed": "pages closed", "engine_quit_requested": "engine asked",
    "engine_stopping": "EngineStopping", "engine_stopped": "EngineStopped",
    "helpers_waited": "helper wait done", "exit": "Exit",
}


def main(arguments=()):
    options = parse(arguments)
    if options.compare:
        print(compare(*(json.loads(Path(path).read_text()) for path in options.compare)))
        return 0
    from . import sidebar_scroll
    started = datetime.now(timezone.utc)
    output = Path(options.output) if options.output else BUILD / started.strftime("%Y%m%dT%H%M%SZ")
    output.mkdir(parents=True, exist_ok=True)
    watcher = build_watcher()
    app = Path(options.app).resolve() if options.app else sidebar_scroll.build_app(options)
    results = {"started": started.isoformat(), "app": str(app), "commit": sidebar_scroll.app_commit(app, options),
               "options": {key: value for key, value in vars(options).items() if key != "compare"}, "runs": []}
    try:
        measure(app, watcher, options, results)
    finally:
        (output / "results.json").write_text(json.dumps(results, indent=2))
        table = render(results)
        (output / "results.md").write_text(table + "\n")
        print(table)
        print(f"Quit timing results: {output / 'results.json'}", flush=True)
    if not results["runs"] or any(run.get("error") for run in results["runs"]):
        raise ValueError("quit-timing: a run failed; see the table above")
    return 0


def parse(arguments):
    parser = argparse.ArgumentParser(prog="make quit-timing")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--app")
    source.add_argument("--ref")
    parser.add_argument("--configuration", default="Release")
    parser.add_argument("--restored", type=int, default=50)
    parser.add_argument("--live", type=int, default=10)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--settle", type=float, default=5)
    parser.add_argument("--warmup", type=float, default=20)
    parser.add_argument("--output")
    parser.add_argument("--keep", action="store_true")
    parser.add_argument("--compare", nargs=2, metavar=("BEFORE", "AFTER"))
    return parser.parse_args(list(arguments))


def build_watcher(source=WATCHER_SOURCE, directory=BUILD):
    """The watcher, compiled once per version of its source."""
    digest = hashlib.sha256(source.read_bytes()).hexdigest()[:12]
    binary = directory / f"watcher-{digest}"
    if not binary.is_file():
        directory.mkdir(parents=True, exist_ok=True)
        partial = binary.with_suffix(".partial")
        subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "5", "-o", str(partial), str(source)], check=True)
        partial.replace(binary)
    return binary


def say(message):
    print(f"[quit timing] {message}", flush=True)


# MARK: - Runs

def measure(app, watcher, options, results):
    from . import load_ladder, sidebar_scroll
    from .core import benchmark_fixture
    PROFILES.mkdir(parents=True, exist_ok=True)
    storage = Path(tempfile.mkdtemp(prefix="quit-timing-", dir=PROFILES))
    profile = storage / "windowed"
    try:
        with benchmark_fixture.Server() as server:
            say(f"first launch on a new profile, {options.warmup:.0f} s warm-up")
            first = sidebar_scroll.Arx(app, profile, server)
            begun = time.monotonic()
            first.launch(server.start_url("start"))
            try:
                if server.beacons.wait_any_since("ready", begun, 120) is None:
                    raise ValueError("Arx's first launch never showed its start page")
                time.sleep(options.warmup)
            finally:
                first.quit()
            workspace = profile / "arx-workspace.json"
            if not workspace.is_file():
                raise ValueError("Arx left no workspace to put tabs in")
            pristine = json.loads(workspace.read_text())
            for index in range(1, options.runs + 1):
                run = f"quit{index}"
                # In place, every run from the same tabs: a copied profile fails Arx's installation-identity check.
                workspace.write_text(json.dumps(load_ladder.with_tabs(json.loads(json.dumps(pristine)), [
                    {"title": f"Quit timing {tab}", "url": server.tab_url(tab, f"restored-{run}")}
                    for tab in range(1, options.restored + 1)
                ])))
                answer = quit_once(app, profile, server, watcher, options, run)
                answer["run"] = index
                results["runs"].append(answer)
                say(f"run {index}: " + describe(answer))
                if answer.get("error"):
                    break
                time.sleep(2)
    finally:
        if not options.keep:
            shutil.rmtree(storage, ignore_errors=True)


def quit_once(app, profile, server, watcher, options, run):
    """One launch with live tabs, then one timed quit; the watcher's answer and the signposts."""
    from . import benchmark
    environment = dict(os.environ, **benchmark.ARX_ENVIRONMENT, ARX_ENGINE_PROFILE=str(profile),
                       ARX_ENGINE_URL=server.start_url(run), ARX_BENCHMARK_DRIVER="1")
    begun = time.monotonic()
    process = subprocess.Popen([str(app / "Contents/MacOS/Arx")], env=environment, stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    try:
        driver = benchmark.Driver(process)
        if server.beacons.wait_any_since("ready", begun, 120) is None:
            return {"error": "the start page never reported ready"}
        for _ in range(5):  # macOS may refuse activation while another app is in use
            if driver.send("activate").get("ok"):
                break
            time.sleep(1)
        else:
            return {"error": "Arx couldn't become the active app"}
        opener = benchmark.Native(Opener(server))
        for tab in range(1, options.live + 1):
            opener.new_tab(driver, server.tab_url(tab, f"live-{run}"), server.tab_id(tab, f"live-{run}"))
        time.sleep(options.settle)
        with Signposts() as signposts:
            completed = subprocess.run([str(watcher), str(process.pid), "60"], capture_output=True, text=True,
                                       timeout=120)
            process.wait(timeout=60)
        try:
            answer = json.loads(completed.stdout)
        except json.JSONDecodeError:
            return {"error": completed.stderr.strip() or f"the watcher exited with {completed.returncode}"}
        if answer.get("error"):
            return answer
        answer.update(signposts.offsets(process.pid, answer["requested"]))
        answer.update(restored=options.restored, live=options.live, exit_code=process.returncode)
        return answer
    except (subprocess.TimeoutExpired, ValueError) as error:
        return {"error": str(error) or "timed out"}
    finally:
        if process.poll() is None:
            process.send_signal(signal.SIGKILL)
            process.wait(timeout=10)


class Opener:
    """What `benchmark.Native.new_tab` reads from its Arx: the fixture server."""

    def __init__(self, server):
        self.server = server


class Signposts:
    """`log stream` of Arx's Quit signposts while a quit runs, as `benchmark.LaunchMarks` reads Launch's."""

    def __init__(self, settle=1.0):
        self.settle, self.lines, self.process = settle, [], None

    def __enter__(self):
        self.process = subprocess.Popen(
            ["/usr/bin/log", "stream", "--signpost", "--style", "ndjson", "--predicate", PREDICATE],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        ready = selectors.DefaultSelector()
        ready.register(self.process.stdout, selectors.EVENT_READ)
        if ready.select(10):
            self.process.stdout.readline()  # the filter is installed
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()
        return self

    def read(self):
        for line in self.process.stdout:
            self.lines.append(line.decode(errors="replace"))

    def __exit__(self, *_):
        time.sleep(self.settle)  # the stream delivers a little after the event
        self.process.terminate()
        self.process.wait(timeout=10)
        self.reader.join(timeout=5)
        return False

    def offsets(self, pid, requested):
        """Milliseconds from `requested` (Mach continuous seconds) to the first of each mark."""
        from .core import process_metrics
        found = {}
        for line in self.lines:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("processID") != pid:
                continue
            name, kind = event.get("signpostName"), event.get("signpostType")
            for column, mark, mark_kind in MARKS:
                if name == mark and kind == mark_kind and column not in found:
                    found[column] = (event["machTimestamp"] * process_metrics.TICKS_TO_SECONDS - requested) * 1000
        return found


# MARK: - Report

def describe(answer):
    if answer.get("error"):
        return f"failed: {answer['error']}"
    parts = [f"{TITLES[column]} {cell(answer.get(column))} ms" for column in WATCHED]
    return ", ".join(parts) + f" ({answer.get('helpers', 0)} helpers, {answer.get('helpers_left', 0)} left)"


def columns(results):
    present = [column for column, _, _ in MARKS if any(column in run for run in results["runs"])]
    return list(WATCHED) + present


def medians(results, keys):
    values = {}
    for key in keys:
        numbers = [run[key] for run in results["runs"] if isinstance(run.get(key), (int, float))]
        values[key] = statistics.median(numbers) if numbers else None
    return values


def cell(value):
    return "–" if value is None else f"{value:.0f}"


def render(results):
    keys = columns(results)
    options = results.get("options", {})
    lines = [f"Quit timing, {options.get('restored')} restored + {options.get('live')} live tabs, "
             f"{results.get('commit') or results.get('app')}: milliseconds after the quit request", "",
             "| run | " + " | ".join(TITLES[key] for key in keys) + " |",
             "|---|" + "---:|" * len(keys)]
    for run in results["runs"]:
        if run.get("error"):
            lines.append(f"| {run.get('run')} | failed: {run['error']} |")
            continue
        lines.append(f"| {run['run']} | " + " | ".join(cell(run.get(key)) for key in keys) + " |")
    middle = medians(results, keys)
    lines.append("| median | " + " | ".join(cell(middle[key]) for key in keys) + " |")
    return "\n".join(lines)


def compare(before, after):
    keys = list(dict.fromkeys(columns(before) + columns(after)))
    old, new = medians(before, keys), medians(after, keys)
    lines = ["| median ms | before | after | change |", "|---|---:|---:|---:|"]
    for key in keys:
        change = "–" if old[key] is None or new[key] is None else f"{new[key] - old[key]:+.0f}"
        lines.append(f"| {TITLES[key]} | {cell(old[key])} | {cell(new[key])} | {change} |")
    return "\n".join(lines)
