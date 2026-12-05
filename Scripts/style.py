"""Advisory style checks: CaptureContext's swift-format fork in lint mode, then SwiftLint (DEV-1280).

Both tools get the same explicit file list: Arx's own Swift files as Git sees them, never `Forks/`,
vendored or ignored files, or build output such as `vendor/bundle` and `Packages/*/.build`.
SwiftLint gets the production part of that list. Every finding is a warning printed as
`path:line:column: warning: [rule] message`, or as a GitHub workflow annotation when
GITHUB_ACTIONS is true. `make style` exits 0 whatever the tools find and fails only when a tool
itself crashes. A binary that isn't installed, or a swift-format that isn't the fork mise.toml
pins, is reported as skipped. Nothing is rewritten: `make format` does that, with swift-format
on the same files. `.swift-format` holds the changes from the fork's defaults.
"""

import collections
import fnmatch
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tomllib

from .core.paths import ROOT

# Kept as copied from upstream, with its MIT notice: not Arx's code to restyle.
VENDORED = {"Packages/extensions/Sources/Files/Files.swift"}
# Directories that never hold Arx's own sources, wherever they sit: build output, dependency
# checkouts and installed gems. Git ignores most of them; this keeps them out when it doesn't.
SKIPPED_DIRECTORIES = {".build", ".swiftpm", "build", "DerivedData", "Forks", "vendor"}
# SwiftLint checks production code only, as `.swiftlint.yml` says: these top-level folders,
# without tests, manifests or prototypes. A test keeps this list and the config in step.
PRODUCTION_ROOTS = ("Containers/", "Packages/", "Previews/", "Sources/")
NOT_PRODUCTION = ("Packages/*/Package.swift", "Packages/*/Tests/*", "Packages/engine/Prototypes/*", "Previews/*/Tests/*")

SWIFT_FORMAT = "swift-format"
# The fork's mise.toml key; the version it pins is the one `make style` and `make format` accept.
SWIFT_FORMAT_PIN = "github:capturecontext/swift-format"

FINDING = re.compile(r"^(?P<path>[^:\n]+):(?P<line>\d+):(?P<column>\d+): (?:warning|error): (?P<rest>.*)$")
SWIFT_FORMAT_RULE = re.compile(r"^\[(?P<rule>[a-z-]+)\] (?P<message>.*)$")
SWIFTLINT_RULE = re.compile(r"^(?P<message>.*) \((?P<rule>[a-z_]+)\)$")
# swift-format reports a file it can't parse without a rule ID.
UNPARSABLE_RULE = "unparsable"

# Exit codes that mean "ran and found something", not a crash. swift-format exits 1 for a file
# it can't parse.
FINDINGS_EXIT_CODES = {SWIFT_FORMAT: {0, 1}, "swiftlint": {0, 2}}
VERSION_ARGUMENTS = {SWIFT_FORMAT: ["--version"], "swiftlint": ["version"]}
PINS = {SWIFT_FORMAT: SWIFT_FORMAT_PIN, "swiftlint": "swiftlint"}

Finding = collections.namedtuple("Finding", "path line column rule message")


def is_own_source(path):
    parts = PurePosixPath(path).parts
    return (
        path.endswith(".swift")
        and path not in VENDORED
        and not any(part in SKIPPED_DIRECTORIES or part.startswith(".") for part in parts[:-1])
    )


def is_production(path):
    return path.startswith(PRODUCTION_ROOTS) and not any(fnmatch.fnmatch(path, pattern) for pattern in NOT_PRODUCTION)


def swift_files(root=ROOT):
    """Arx's own Swift files, relative to `root`: tracked or new but not ignored."""
    listed = subprocess.run(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "*.swift"],
        cwd=root, text=True, capture_output=True, check=True,
    ).stdout.splitlines()
    return sorted(path for path in set(listed) if is_own_source(path) and (Path(root) / path).is_file())


def relative(path, root=ROOT):
    if os.path.isabs(path):
        try:
            return os.path.relpath(path, root)
        except ValueError:
            return path
    return path


def parse(output, tool, root=ROOT):
    """Findings from one tool's `path:line:column: warning|error: …` lines; other lines are dropped.

    swift-format's rule IDs are the swift-style guide's, so they print bare; SwiftLint's carry
    a `swiftlint/` prefix.
    """
    findings = []
    for line in output.splitlines():
        match = FINDING.match(line.strip())
        if not match:
            continue
        if tool == SWIFT_FORMAT:
            rule = SWIFT_FORMAT_RULE.match(match["rest"])
            name, message = (rule["rule"], rule["message"]) if rule else (UNPARSABLE_RULE, match["rest"])
        else:
            rule = SWIFTLINT_RULE.match(match["rest"])
            if not rule:
                continue
            name, message = f"{tool}/{rule['rule']}", rule["message"]
        findings.append(Finding(relative(match["path"], root), int(match["line"]), int(match["column"]), name, message))
    return findings


def escape(value, *, in_property=False):
    value = value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    return value.replace(":", "%3A").replace(",", "%2C") if in_property else value


def format_finding(finding, github):
    if github:
        return (
            f"::warning file={escape(finding.path, in_property=True)},line={finding.line},col={finding.column},"
            f"title={escape(finding.rule, in_property=True)}::{escape(finding.message)}"
        )
    return f"{finding.path}:{finding.line}:{finding.column}: warning: [{finding.rule}] {finding.message}"


def execute_tool(tool, arguments, root=ROOT):
    """Run a tool and return its combined output; raise only when it crashed."""
    result = subprocess.run(arguments, cwd=root, text=True, capture_output=True)
    if result.returncode not in FINDINGS_EXIT_CODES[tool]:
        print(result.stdout + result.stderr, file=sys.stderr)
        raise subprocess.CalledProcessError(result.returncode, arguments)
    return result.stdout + result.stderr


def pinned_version(tool, root=ROOT):
    """The version mise.toml pins for `tool`, from `key = "1.0"` or `key = { version = "1.0", … }`."""
    tools = tomllib.loads((Path(root) / "mise.toml").read_text()).get("tools", {})
    pin = tools.get(PINS[tool])
    return pin.get("version") if isinstance(pin, dict) else pin


def installed_version(tool, binary, root=ROOT):
    version = subprocess.run(
        [binary, *VERSION_ARGUMENTS[tool]], cwd=root, text=True, capture_output=True,
    ).stdout.strip().splitlines()
    return version[-1] if version else "unknown version"


def describe(tool, binary, root=ROOT):
    """`swiftlint 0.65.1`, with the pin when the binary isn't the version mise.toml names."""
    version = installed_version(tool, binary, root)
    pinned = pinned_version(tool, root)
    mismatch = f", not the {pinned} mise.toml pins: {binary}" if pinned and pinned != version else ""
    return f"{tool} {version}{mismatch}"


def swift_format_binary(root=ROOT):
    """The fork's binary, or None with the reason printed.

    Another swift-format (Apple's, from a toolchain) knows none of the guide's rules and formats
    differently, so only the version mise.toml pins is used.
    """
    binary = shutil.which(SWIFT_FORMAT)
    if binary is None:
        print(f"{SWIFT_FORMAT}: skipped, not installed (`mise install` installs the fork mise.toml pins)", flush=True)
        return None
    pinned = pinned_version(SWIFT_FORMAT, root)
    version = installed_version(SWIFT_FORMAT, binary, root)
    if pinned and version != pinned:
        print(
            f"{SWIFT_FORMAT}: skipped, {binary} is {version}, not the CaptureContext fork {pinned} mise.toml pins "
            "(run through `make`, or `mise install`)",
            flush=True,
        )
        return None
    return binary


def main(github=None, root=ROOT):
    """Check the checkout at `root` (this one by default) with tools found here."""
    github = os.environ.get("GITHUB_ACTIONS") == "true" if github is None else github
    files = swift_files(root)
    production = [path for path in files if is_production(path)]
    results = []

    binary = swift_format_binary(root)
    if binary is not None:
        findings = parse(execute_tool(SWIFT_FORMAT, [binary, "lint", "--parallel", *files], root), SWIFT_FORMAT, root)
        results.append((describe(SWIFT_FORMAT, binary, root), findings, len(files)))

    binary = shutil.which("swiftlint")
    if binary is None:
        print("swiftlint: skipped, not installed (`mise install` installs the version in mise.toml)", flush=True)
    else:
        arguments = [binary, "lint", "--quiet", "--force-exclude", "--reporter", "xcode", *production]
        findings = parse(execute_tool("swiftlint", arguments, root), "swiftlint", root)
        results.append((describe("swiftlint", binary, root), findings, len(production)))

    for _, findings, _ in results:
        for finding in sorted(findings):
            print(format_finding(finding, github))

    print(f"Style: advisory warnings for {len(files)} Swift files of Arx's own; nothing failed.", flush=True)
    for name, findings, checked in results:
        counts = collections.Counter(finding.rule.split("/")[-1] for finding in findings)
        detail = ", ".join(f"{rule} {count}" for rule, count in counts.most_common())
        print(f"  {name}: {len(findings)} in {checked} files" + (f" ({detail})" if detail else ""), flush=True)


def format_main(root=ROOT):
    """Rewrite Arx's own Swift files in place with the fork: the files `make style` checks."""
    binary = swift_format_binary(root)
    if binary is None:
        raise ValueError("make format needs the swift-format fork mise.toml pins")
    files = swift_files(root)
    print(f"+ {binary} format --in-place --parallel <{len(files)} Swift files of Arx's own>", flush=True)
    result = subprocess.run([binary, "format", "--in-place", "--parallel", *files], cwd=root)
    # swift-format exits 1 when a file doesn't parse and leaves that file as it was.
    if result.returncode not in FINDINGS_EXIT_CODES[SWIFT_FORMAT]:
        raise subprocess.CalledProcessError(result.returncode, [binary, "format"])
    print(f"Format: {len(files)} Swift files formatted; `git diff --stat` shows what changed.", flush=True)


if __name__ == "__main__":
    from .core.process import execute
    raise SystemExit(execute(main))
