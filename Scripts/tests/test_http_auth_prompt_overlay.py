"""HTTP sign-in prompts reach Arx before Chrome builds its dialog (ABI63, #8)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.engine import http_auth_prompt_overlay as overlay


def prepare(root):
    for relative, old, _ in overlay.patches():
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a") as stream:
            stream.write(old + "\n")


def snapshot(root):
    return {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}


class HttpAuthPromptOverlayTests(unittest.TestCase):
    def test_apply_is_repeatable_and_asks_the_embedder_first(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root)
            overlay.apply(root)
            first = snapshot(root)
            overlay.apply(root)
            self.assertEqual(first, snapshot(root))

            source = (root / overlay.SOURCE).read_text()
            self.assertIn('#include "chrome/browser/arx/http_auth_hooks.h"  // nogncheck', source)
            self.assertEqual(source.count("void arx::SetHttpAuthPrompt("), 1)
            # The embedder is asked before anything else ShowLoginPrompt does.
            show = source.index("void LoginHandler::ShowLoginPrompt(const GURL& request_url) {")
            self.assertLess(source.index("g_arx_http_auth_prompt(this, request_url)", show), show + 400)
            # Both ways a handler ends tell the embedder.
            self.assertEqual(source.count("g_arx_http_auth_prompt_closed(this);"), 2)
            close = source.index("void LoginHandler::CloseContents() {")
            self.assertLess(source.index("g_arx_http_auth_prompt_closed(this);", close),
                            source.index("  CloseDialog();\n}", close))
            header = (root / overlay.HEADER).read_text()
            self.assertEqual(header.count("bool arx_prompt_shown_ = false;"), 1)

    def test_every_changed_anchor_fails_closed(self):
        for index, (relative, old, _) in enumerate(overlay.patches()):
            with self.subTest(index=index), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prepare(root)
                path = root / relative
                path.write_text(path.read_text().replace(old, "changed upstream\n"))
                with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                    overlay.apply(root)

    def test_anchors_are_upstream_lines(self):
        # Anchors must not come from another overlay's inserted text.
        from Scripts.engine import http_auth_overlay, unattended_prompts_overlay
        inserted = [new for module in (http_auth_overlay, unattended_prompts_overlay)
                    for _, _, new in module.patches()]
        for _, old, _ in overlay.patches():
            for text in inserted:
                self.assertNotIn(old, text)


if __name__ == "__main__":
    unittest.main()
