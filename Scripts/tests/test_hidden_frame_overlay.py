"""A page the app keeps drawn holds its compositor and frame while it's hidden (DEV-1539)."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from Scripts.engine import hidden_frame_overlay as overlay
from Scripts.engine import occluded_frame_overlay as occluded
from Scripts.tests import test_occluded_frame_overlay as kept


def view_methods():
    """The overlay's own Hide() branch and methods, as members of the harness's View."""
    source = next(after for path, _, after in overlay.patches() if path == overlay.VIEW)
    setter, hide = source.split("void RenderWidgetHostViewMac::Hide() {\n", 1)
    branch = hide[hide.index("  if (arx_keeps_hidden_frame_) {"):hide.rindex("  is_visible_ = false;\n")]
    return setter.replace("RenderWidgetHostViewMac::", ""), branch


MAIN = r"""
int main() {
  {  // Kept: hidden and back with the same compositor and frame.
    View view;
    view.ArxSetKeepsHiddenFrame(true);
    assert(!view.ArxHoldsHiddenFrame());
    view.Hide();
    assert(view.host_hidden && view.ArxHoldsHiddenFrame());
    assert(view.compositor.compositor_ && view.compositor.host_.shown);
    view.Show();
    assert(!view.ArxHoldsHiddenFrame() && !view.host_hidden);
    assert(view.compositor.created_ == 1 && view.compositor.destroyed_ == 0);
  }
  {  // Not kept: hidden as upstream hides it.
    View view;
    view.Hide();
    assert(!view.ArxHoldsHiddenFrame() && !view.compositor.compositor_);
  }
  {  // Hidden while its window was occluded: still kept.
    View view;
    view.ArxSetKeepsHiddenFrame(true);
    view.WasOccluded();
    view.Hide();
    assert(view.ArxHoldsHiddenFrame() && view.compositor.created_ == 1);
  }
  {  // No longer kept while hidden: dropped then, and drawn anew when shown.
    View view;
    view.ArxSetKeepsHiddenFrame(true);
    view.Hide();
    view.ArxSetKeepsHiddenFrame(false);
    assert(!view.ArxHoldsHiddenFrame() && !view.compositor.compositor_ && !view.compositor.host_.shown);
    view.Show();
    assert(view.compositor.compositor_ && view.compositor.created_ == 2);
  }
  {  // No longer kept while only occluded: the occluded overlay's own rule stands.
    View view;
    view.ArxSetKeepsHiddenFrame(true);
    view.WasOccluded();
    view.ArxSetKeepsHiddenFrame(false);
    assert(view.compositor.compositor_ && view.compositor.ArxKeepsOccludedCompositor());
  }
  {  // Memory pressure drops it, and it's shown again with a new compositor.
    View view;
    view.ArxSetKeepsHiddenFrame(true);
    view.Hide();
    Pressure(base::MEMORY_PRESSURE_LEVEL_MODERATE);
    assert(!view.ArxHoldsHiddenFrame() && !view.compositor.compositor_);
    view.Show();
    assert(view.compositor.compositor_ && !view.ArxHoldsHiddenFrame());
  }
}
"""


class HiddenFrameOverlayTests(unittest.TestCase):
    def test_apply_is_repeatable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            kept.prepare(root, overlay.patches())
            overlay.apply(root)
            first = kept.snapshot(root)
            overlay.apply(root)
            self.assertEqual(first, kept.snapshot(root))
            self.assertTrue((root / "content/public/browser/arx_hidden_frame.h").is_file())

    def test_changed_anchor_fails_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            kept.prepare(root, [(relative, old.replace(" ", "  ", 1), new) for relative, old, new in overlay.patches()])
            with self.assertRaisesRegex(ValueError, "anchor changed"):
                overlay.apply(root)

    def test_both_overlays_go_on_one_tree_in_either_state(self):
        """Neither overlay may break the other's anchors, on a fresh tree or a patched one."""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            view = root / overlay.VIEW
            kept.prepare(root, [patch for patch in overlay.patches() if patch[0] != overlay.VIEW])
            kept.prepare(root, [patch for patch in occluded.patches() if patch[0] != overlay.VIEW])
            view.write_text("void RenderWidgetHostViewMac::Hide() {\n  is_visible_ = false;\n"
                            "  ns_view_->SetVisible(is_visible_);\n"
                            "  browser_compositor_->SetViewVisible(is_visible_);\n  WasOccluded();\n}\n")
            for _ in range(2):
                occluded.apply(root)
                overlay.apply(root)
            self.assertEqual(view.read_text().count("ArxDropOccludedCompositor"), 2)

    def test_anchors_are_upstream_text_only(self):
        for _, before, _ in overlay.patches():
            self.assertNotIn("Arx", before)
            self.assertNotIn("arx_", before)

    def test_kept_page_lifetime(self):
        setter, branch = view_methods()
        harness = kept.HARNESS[:kept.HARNESS.index("int main() {")]
        hidden = kept.inserted("void BrowserCompositorMac::SetRenderWidgetHostIsHidden(bool hidden) {\n").split("{\n", 1)[1]
        visible = kept.inserted("void BrowserCompositorMac::SetViewVisible(bool visible) {\n")
        visible = visible[visible.index("void BrowserCompositorMac::ArxDropOccludedCompositor()"):
                          visible.index("void BrowserCompositorMac::ArxLogOcclusion")]
        pressure = kept.inserted("std::set<BrowserCompositorMac*>& GetBrowserCompositors() {\n")
        pressure = pressure[pressure.index("// Arx: drops every compositor"):]
        detached = kept.inserted("  // The compositor is now detached.").split("state_ = HasNoCompositor;\n", 1)[1]
        drop = kept.inserted("  browser_compositor_->SetViewVisible(is_visible_);\n  WasOccluded();\n")
        program = (harness.replace("HIDDEN", hidden).replace("VISIBLE", visible).replace("DETACHED", detached)
                   .replace("  void Hide() {\n", "  struct NSViewStub { void SetVisible(bool) {} } stub, *ns_view_ = &stub;\n"
                            "  bool arx_keeps_hidden_frame_ = false;\n" + setter + "  void Hide() {\n" + branch)
                   .replace("HIDE", drop).replace("PRESSURE\n", ""))
        program = program.replace("using namespace content;",
                                  kept.pressure_after(pressure) + "using namespace content;", 1) + MAIN
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "kept.cc"
            source.write_text(program)
            binary = Path(directory) / "kept"
            build = subprocess.run(["xcrun", "clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror", str(source),
                                    "-o", str(binary)], capture_output=True, text=True, timeout=60)
            self.assertEqual(build.returncode, 0, build.stderr)
            subprocess.run([str(binary)], check=True, capture_output=True, timeout=10)

    def test_the_overlay_is_applied_compiled_and_identifies_the_engine(self):
        engine = Path(__file__).parents[1] / "engine"
        applied = (engine / "overlay.py").read_text()
        self.assertLess(applied.index("apply_occluded_frame(source)"), applied.index("apply_hidden_frame(source)"))
        for symbol in ("SetPageKept", "PageHoldsFrame", "PageHasPainted"):
            self.assertIn(f'"_ArxEngine{symbol}"', applied)
        self.assertIn('"Scripts/engine/hidden_frame_overlay.py"', (engine / "artifact.py").read_text())
        build = (engine / "build.py").read_text()
        self.assertIn('"//content/browser/renderer_host/arx_hidden_frame.mm"', build)
        self.assertIn('"page_keep_bridge.mm"', build)


if __name__ == "__main__":
    unittest.main()
