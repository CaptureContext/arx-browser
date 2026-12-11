"""Execute the production form preflight/baseline/setter with deterministic peers."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from Scripts.engine import form_actions_overlay
from Scripts.engine.config import PACKAGE
from Scripts.engine.overlay import replace_once


class ReferenceFormNativeTests(unittest.TestCase):
    def test_property_baselines_atomic_setters_bounds_and_reentrant_effects(self):
        contract = (PACKAGE / "Native/inspection/form_action_contract.h").read_text()
        contract = contract[contract.index("enum class ArxFormBaselineStatus"):contract.index("BLINK_EXPORT ArxFormBaselineStatus")]
        fixture = (Path(__file__).parent / "fixtures/reference_form_policy.cc").read_text()
        fixture = fixture.replace("// PRODUCTION_FORM_CONTRACT", contract)
        fixture = fixture.replace("// PRODUCTION_FORM_HELPER", (PACKAGE / "Native/inspection/form_action_helper.inc").read_text())
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "form.cc"
            source.write_text(fixture)
            binary = root / "form"
            compiled = subprocess.run(
                ["xcrun", "clang++", "-std=c++20", "-Wall", "-Werror", "-fsanitize=address,undefined",
                 str(source), "-o", str(binary)], capture_output=True, text=True, timeout=30,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            executed = subprocess.run([str(binary)], capture_output=True, text=True, timeout=5)
            self.assertEqual(executed.returncode, 0, executed.stdout + executed.stderr)

    def test_prepared_tree_with_the_text_and_search_helper_upgrades_once(self):
        # DEV-1060: an engine tree patched before email, url and tel were accepted.
        relative, anchor, current = form_actions_overlay.patches()[1]
        previous = current.replace(form_actions_overlay.KINDS_CURRENT, form_actions_overlay.KINDS_PREVIOUS, 1)
        self.assertNotEqual(previous, current)
        for installed in (previous, current, anchor):
            with self.subTest(installed=installed[:20]), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / relative
                path.parent.mkdir(parents=True)
                path.write_text("// before\n" + installed + "\n// after\n")
                for _ in range(2):
                    form_actions_overlay.upgrade_previous(Path(directory))
                    replace_once(path, anchor, current)
                text = path.read_text()
                self.assertEqual(text.count(current), 1)
                self.assertEqual(text.count("ArxFormBaselineStatus CaptureFormBaselineForArxInspection("), 1)
                self.assertIn("kInputTelephone", text)

    def test_duplicate_installed_helpers_are_refused(self):
        relative, _, current = form_actions_overlay.patches()[1]
        previous = current.replace(form_actions_overlay.KINDS_CURRENT, form_actions_overlay.KINDS_PREVIOUS, 1)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / relative
            path.parent.mkdir(parents=True)
            path.write_text(previous + current)
            with self.assertRaisesRegex(ValueError, "duplicate form helper"):
                form_actions_overlay.upgrade_previous(Path(directory))
