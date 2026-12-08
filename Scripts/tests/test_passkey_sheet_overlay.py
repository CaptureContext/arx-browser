"""Arx's own passkey sheet and the Passkeys setting reach Chrome's WebAuthn code (DEV-1442, DEV-1488, DEV-1492)."""

from pathlib import Path
import re
import shutil
import tempfile
import unittest

from Scripts.engine import passkey_sheet_overlay as overlay
from Scripts.engine.config import SOURCE

FIXTURES = Path(__file__).parent / "fixtures/passkey-sheet-overlay"
FILES = (overlay.VIEWS, overlay.CONTROLLER, overlay.DELEGATE)


def prepare(root, origin=None):
    for relative in FILES:
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2((origin / relative) if origin else FIXTURES / Path(relative).name, target)


def function(source, name):
    return re.search(r"\n[^\n]*" + re.escape(name) + r"\(.*?\n}\n", source, re.S).group(0)


class PasskeySheetOverlayTests(unittest.TestCase):
    def applied(self, directory):
        root = Path(directory)
        prepare(root)
        overlay.apply(root)
        return {relative: (root / relative).read_text() for relative in FILES}

    def test_apply_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            first = self.applied(directory)
            overlay.apply(Path(directory))
            for relative in FILES:
                self.assertEqual(first[relative], (Path(directory) / relative).read_text(), relative)
                self.assertEqual(first[relative].count(overlay.HOOKS), 1, relative)

    def test_arx_sheet_comes_before_chromes_dialog(self):
        with tempfile.TemporaryDirectory() as directory:
            views = self.applied(directory)[overlay.VIEWS]
            create = function(views, "AuthenticatorRequestDialogViewController::Create")
            # The factory runs first, and Chrome's own dialog is still built when it declines.
            self.assertLess(create.index("g_arx_passkey_sheet(web_contents, model)"),
                            create.index("WebContentsModalDialogManager::FromWebContents"))
            self.assertIn("return std::make_unique<AuthenticatorRequestDialogViewControllerViews>", create)
            self.assertIn("void arx::SetPasskeySheetFactory(PasskeySheetFactory factory)", views)

    def test_the_setting_routes_modal_requests_before_chromes_own_choice(self):
        with tempfile.TemporaryDirectory() as directory:
            controller = self.applied(directory)[overlay.CONTROLLER]
            definition = "arx::PasskeySource arx::PasskeySourceFor(content::RenderFrameHost* frame)"
            self.assertIn(definition, controller)
            self.assertLess(controller.index(definition),
                            controller.index("void AuthenticatorRequestDialogController::StartFlow("))
            guided = controller[controller.index("StartGuidedFlowForMostLikelyTransportOrShowMechanismSelection() {"):]
            routing = guided.index("switch (arx::PasskeySourceFor(MaybeGetRenderFrameHost()))")
            self.assertLess(routing, guided.index("  if (pending_step_) {"))
            block = guided[routing:guided.index("  if (pending_step_) {")]
            apple = block[block.index("case arx::PasskeySource::kApplePasswords:"):block.index("case arx::PasskeySource::kAlwaysAsk:")]
            self.assertIn("StartICloudKeychain();", apple)
            self.assertIn("if (!icloud_lacks_allowed)", apple)
            ask = block[block.index("case arx::PasskeySource::kAlwaysAsk:"):block.index("case arx::PasskeySource::kChromium:")]
            self.assertIn("SetCurrentStep(Step::kSelectPriorityMechanism);", ask)
            self.assertIn("SetCurrentStep(Step::kMechanismSelection);", ask)
            self.assertNotIn("StartICloudKeychain", ask)
            # Only modal requests; autofill and immediate requests keep Chrome's behaviour.
            self.assertIn("ui_presentation() == UIPresentation::kModal &&", guided[:routing])

    def test_apple_passwords_cancel_does_not_start_over(self):
        with tempfile.TemporaryDirectory() as directory:
            controller = self.applied(directory)[overlay.CONTROLLER]
            denied = function(controller, "AuthenticatorRequestDialogController::OnUserConsentDenied")
            guard = denied.index("arx::PasskeySourceFor(MaybeGetRenderFrameHost()) != arx::PasskeySource::kApplePasswords")
            self.assertLess(guard, denied.index("StartOver();"))

    def test_chromium_choice_hides_apple_passwords(self):
        with tempfile.TemporaryDirectory() as directory:
            delegate = self.applied(directory)[overlay.DELEGATE]
            configure = function(delegate, "ChromeAuthenticatorRequestDelegate::ConfigureICloudKeychain")
            self.assertIn("request_source == RequestSource::kWebAuthentication &&\n"
                          "      arx::PasskeySourceFor(GetRenderFrameHost()) != arx::PasskeySource::kChromium);", configure)

    def test_a_tree_patched_by_the_first_version_gets_the_profile_resolver_once(self):
        # DEV-1492: the first version read one app-wide source. Its text is replaced, not
        # patched a second time beside it.
        first = {overlay.ARX_START_FLOW: overlay.ARX_START_FLOW_V1,
                 overlay.ARX_GUIDED_FLOW: overlay.ARX_GUIDED_FLOW_V1,
                 overlay.ARX_CONSENT_DENIED: overlay.ARX_CONSENT_DENIED_V1,
                 overlay.ARX_ALLOW_ICLOUD: overlay.ARX_ALLOW_ICLOUD_V1}
        with tempfile.TemporaryDirectory() as fresh, tempfile.TemporaryDirectory() as upgraded:
            expected = self.applied(fresh)
            root = Path(upgraded)
            prepare(root)
            for relative, before, after in overlay.patches():
                path = root / relative
                path.write_text(path.read_text().replace(before, first.get(after, after), 1))
            self.assertIn("arx::CurrentPasskeySource()", (root / overlay.CONTROLLER).read_text())
            overlay.apply(root)
            for relative in FILES:
                text = (root / relative).read_text()
                self.assertEqual(text, expected[relative], relative)
                self.assertNotIn("CurrentPasskeySource", text, relative)

    def test_changed_anchor_fails_closed(self):
        for relative, anchor, _ in overlay.patches():
            lines = anchor.splitlines(keepends=True)
            for index, line in enumerate(lines):
                if not line.strip() or line.strip() in ("}", "{"):
                    continue
                changed = "".join(lines[:index] + [line.rstrip("\n") + " // changed upstream\n"] + lines[index + 1:])
                with self.subTest(file=relative, line=line), tempfile.TemporaryDirectory() as directory:
                    prepare(Path(directory))
                    target = Path(directory) / relative
                    target.write_text(target.read_text().replace(anchor, changed, 1))
                    with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                        overlay.apply(Path(directory))

    @unittest.skipUnless(all((SOURCE / relative).is_file() for relative in FILES), "no prepared Chromium tree")
    def test_anchors_match_the_prepared_chromium_tree(self):
        with tempfile.TemporaryDirectory() as directory:
            prepare(Path(directory), origin=SOURCE)
            overlay.apply(Path(directory))
            self.assertIn("g_arx_passkey_sheet", (Path(directory) / overlay.VIEWS).read_text())


if __name__ == "__main__":
    unittest.main()
