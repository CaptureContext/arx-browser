"""DEV-1487: what the Apple Passwords experiment gates, and nothing more.

Max: the experiment is reading passwords through Apple's private Passwords helper, plus pairing.
Arx's key, the grouped list, ask-first and the icons are regular features. A normal build must
neither declare nor link the helper's client, nor compile pairing: this checks the manifests and
the app's Swift sources, so it holds without building both kinds of app.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACKAGES = ROOT / "Packages"

# Declared only when the build sets ARX_APW_EXPERIMENT=1.
EXPERIMENT_PACKAGE_NAMES = ("PasswordsHelperClient", "_ApplePasswordsHelper", "swift-keychain-tools")

# Code that exists only for the Apple Passwords source or pairing.
EXPERIMENT_CODE = re.compile(
    r"\b(PasswordsHelper\w*|PairingSheet\w*|PairingFlow|PairingCode\w*|ApplePasswordsAutofill|"
    r"applePasswordsLog|applePasswordsPair\w*|passwordsHelper)\b"
)

# Sources compiled into both kinds of app.
APP_SOURCES = ("features/Sources", "services/Sources/BrowserEngineClient", "design-system/Sources")


def ungated_lines(text):
    """The lines a normal build compiles: outside `#if APPLE_PASSWORDS_EXPERIMENT`, and inside its
    `#else` or an `#if !APPLE_PASSWORDS_EXPERIMENT`. Comments don't count."""
    stack = []  # per open #if: whether a normal build compiles what follows
    for number, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if stripped.startswith("#if "):
            condition = stripped[4:].strip()
            if condition == "APPLE_PASSWORDS_EXPERIMENT":
                stack.append(False)
            elif condition == "!APPLE_PASSWORDS_EXPERIMENT":
                stack.append(True)
            else:
                stack.append(None)  # some other condition: as its parent
            continue
        if stripped.startswith("#else") and stack:
            if stack[-1] is not None:
                stack[-1] = not stack[-1]
            continue
        if stripped.startswith("#endif") and stack:
            stack.pop()
            continue
        if stripped.startswith("//"):
            continue
        if all(state is not False for state in stack):
            yield number, line


def gated_regions(text):
    """Each run of lines only an experiment build compiles, with its first line's number."""
    stack = []
    region, start = [], None
    for number, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        directive = stripped.startswith(("#if ", "#else", "#endif"))
        if directive:
            if region:
                yield start, region
                region, start = [], None
            if stripped.startswith("#if "):
                condition = stripped[4:].strip()
                stack.append({"APPLE_PASSWORDS_EXPERIMENT": False, "!APPLE_PASSWORDS_EXPERIMENT": True}.get(condition))
            elif stripped.startswith("#else") and stack and stack[-1] is not None:
                stack[-1] = not stack[-1]
            elif stripped.startswith("#endif") and stack:
                stack.pop()
            continue
        if any(state is False for state in stack):
            if not region:
                start = number
            region.append(line)
    if region:
        yield start, region


class ApplePasswordsBoundaryTests(unittest.TestCase):
    def test_the_manifests_declare_the_helper_only_for_the_experiment(self):
        for manifest in sorted(PACKAGES.glob("*/Package.swift")):
            text = manifest.read_text()
            gate = text.find("if applePasswordsExperiment {")
            for name in EXPERIMENT_PACKAGE_NAMES:
                for match in re.finditer(re.escape(f'"{name}"'), text):
                    with self.subTest(manifest=manifest.parent.name, name=name):
                        self.assertNotEqual(gate, -1, "a manifest names the helper without the switch")
                        self.assertGreater(match.start(), gate, "named before the experiment's block")

    def test_a_normal_build_compiles_no_helper_or_pairing_code(self):
        found = []
        for folder in APP_SOURCES:
            for source in sorted((PACKAGES / folder).rglob("*.swift")):
                for number, line in ungated_lines(source.read_text()):
                    code = line.split("//", 1)[0]
                    if EXPERIMENT_CODE.search(code):
                        found.append(f"{source.relative_to(ROOT)}:{number}: {line.strip()}")
        self.assertEqual(found, [], "\n".join(found))

    def test_the_flag_gates_only_apple_passwords_and_pairing(self):
        # Max: Arx's key, the grouped list, ask-first, the icons and the Open Passwords row are
        # regular. Each region only an experiment build compiles has to say it's about Apple
        # Passwords or pairing, so a regular feature can't slip behind the flag.
        about = re.compile(r"(?i)apple ?passwords|pairing|PasswordsHelper|providerOnly")
        found = []
        for folder in APP_SOURCES:
            for source in sorted((PACKAGES / folder).rglob("*.swift")):
                for start, region in gated_regions(source.read_text()):
                    if not about.search("\n".join(region)):
                        found.append(f"{source.relative_to(ROOT)}:{start}: {' / '.join(line.strip() for line in region)[:120]}")
        self.assertEqual(found, [], "\n".join(found))

    def test_the_gate_reader_follows_else_and_negation(self):
        text = "\n".join([
            "a",
            "#if APPLE_PASSWORDS_EXPERIMENT",
            "b",
            "#else",
            "c",
            "#endif",
            "#if !APPLE_PASSWORDS_EXPERIMENT",
            "d",
            "#endif",
            "#if DEBUG",
            "e",
            "#endif",
        ])
        self.assertEqual([line for _, line in ungated_lines(text)], ["a", "c", "d", "e"])


if __name__ == "__main__":
    unittest.main()
