"""A page keeps its compositor and frame while its window is on another OS workspace."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from Scripts.engine import occluded_frame_overlay as overlay


def prepare(root, patches):
    for relative, old, _ in patches:
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a") as stream:
            stream.write(old + "\n")


def snapshot(root):
    return {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}


def inserted(anchor_start):
    """The overlay's replacement whose anchor starts with `anchor_start`."""
    return next(after for _, before, after in overlay.patches() if before.startswith(anchor_start))


# The overlay's own code, compiled against stubs that behave as upstream's
# BrowserCompositorMac does: TransitionToState destroys an own compositor whenever the
# state changes, and hiding the frame host lets its frame be evicted.
HARNESS = r"""
#include <cassert>
#include <cstdlib>
#include <set>
#include <vector>
#define LOG(level) if (false) std::cerr
#include <iostream>
#define FROM_HERE 0
namespace base {
enum MemoryPressureLevel { MEMORY_PRESSURE_LEVEL_NONE, MEMORY_PRESSURE_LEVEL_MODERATE, MEMORY_PRESSURE_LEVEL_CRITICAL };
enum class MemoryPressureListenerTag { kTest = 0 };
struct MemoryPressureListener { virtual ~MemoryPressureListener() = default; virtual void OnMemoryPressure(MemoryPressureLevel) = 0; };
struct MemoryPressureListenerRegistration;
std::vector<MemoryPressureListener*>& Listeners() { static std::vector<MemoryPressureListener*> listeners; return listeners; }
struct MemoryPressureListenerRegistration {
  MemoryPressureListenerRegistration(MemoryPressureListenerTag, MemoryPressureListener* listener) { Listeners().push_back(listener); }
};
template <class T> struct NoDestructor { T value; };
}
namespace gfx { struct CALayerParams { unsigned ca_context_id = 0; }; }
namespace content {
class BrowserCompositorMac;
std::set<BrowserCompositorMac*>& GetBrowserCompositors() { static std::set<BrowserCompositorMac*> set; return set; }
PRESSURE
void ArxWatchMemoryPressure();
struct Layer { bool visible_ = true; bool visible() const { return visible_; } void SetVisible(bool v) { visible_ = v; } };
struct FrameHost {
  bool shown = false, attached = false;
  int shows = 0;
  void WasShown(int, int, int) { shown = true; ++shows; }
  void WasHidden() { shown = false; }
  void DetachFromCompositor() { attached = false; }
  void AttachToCompositor() { attached = true; }
  bool HasSavedFrame() const { return shown; }
};
class BrowserCompositorMac {
 public:
  enum State { HasOwnCompositor, HasNoCompositor, UseParentLayerCompositor };
  BrowserCompositorMac() { GetBrowserCompositors().insert(this); SetRenderWidgetHostIsHidden(false); }
  ~BrowserCompositorMac() { TransitionToState(HasNoCompositor); GetBrowserCompositors().erase(this); }
  void SetRenderWidgetHostIsHidden(bool hidden);
  void SetViewVisible(bool visible) { root_layer_->SetVisible(visible); }
  void ArxDropOccludedCompositor();
  bool ArxKeepsOccludedCompositor() const { return arx_kept_for_occlusion_; }
  void SetParentUiLayer(Layer* layer) { parent_ui_layer_ = layer; UpdateState(); }
  void UpdateState() {
    if (parent_ui_layer_) { TransitionToState(UseParentLayerCompositor); return; }
    if (!render_widget_host_is_hidden_) { TransitionToState(HasOwnCompositor); return; }
    TransitionToState(HasNoCompositor);
  }
  void TransitionToState(State new_state) {
    if (state_ == new_state) return;
    delegated_frame_host_->DetachFromCompositor();
    if (state_ == HasOwnCompositor) { compositor_ = false; ++destroyed_; }
    // The compositor is now detached. If this is the target state, we're done.
    state_ = HasNoCompositor;
DETACHED
    if (new_state == HasNoCompositor) { delegated_frame_host_->WasHidden(); return; }
    if (new_state == HasOwnCompositor) { compositor_ = true; ++created_; }
    state_ = new_state;
    delegated_frame_host_->AttachToCompositor();
    delegated_frame_host_->WasShown(0, 0, 0);
  }
  const gfx::CALayerParams* GetLastCALayerParams() const { return compositor_ ? &params_ : nullptr; }
  int GetRendererLocalSurfaceId() const { return 0; }
  void ArxLogOcclusion(const char*) const {}
  State state_ = HasNoCompositor;
  Layer* parent_ui_layer_ = nullptr;
  bool render_widget_host_is_hidden_ = true;
  bool arx_kept_for_occlusion_ = false;
  bool compositor_ = false;
  int created_ = 0, destroyed_ = 0;
  int dfh_size_dip_ = 0;
  gfx::CALayerParams params_;
  Layer layer_;
  Layer* root_layer_ = &layer_;
  FrameHost host_;
  FrameHost* delegated_frame_host_ = &host_;
};
void BrowserCompositorMac::SetRenderWidgetHostIsHidden(bool hidden) {
HIDDEN
}
VISIBLE
// RenderWidgetHostViewMac, as upstream: WasOccluded returns early for a hidden host.
struct View {
  BrowserCompositorMac compositor;
  bool host_hidden = false, is_visible_ = true;
  BrowserCompositorMac* browser_compositor_ = &compositor;
  void WasOccluded() { if (host_hidden) return; host_hidden = true; compositor.SetRenderWidgetHostIsHidden(true); }
  void Show() { is_visible_ = true; compositor.SetViewVisible(true); if (host_hidden) { host_hidden = false; compositor.SetRenderWidgetHostIsHidden(false); } }
  void Hide() {
    is_visible_ = false;
HIDE
  }
};
}
using namespace content;
void Pressure(base::MemoryPressureLevel level) { for (auto* listener : base::Listeners()) listener->OnMemoryPressure(level); }
int main() {
  {  // Occluded and back: the same compositor, its frame shown, nothing destroyed.
    View view;
    view.WasOccluded();
    assert(view.compositor.compositor_ && view.compositor.ArxKeepsOccludedCompositor());
    assert(view.compositor.host_.shown && view.compositor.host_.attached);
    view.Show();
    assert(view.compositor.compositor_ && !view.compositor.ArxKeepsOccludedCompositor());
    assert(view.compositor.created_ == 1 && view.compositor.destroyed_ == 0);
    assert(view.compositor.host_.shows == 2);
  }
  {  // Hidden while occluded (a tab switch, the page leaving its window): torn down.
    View view;
    view.WasOccluded();
    view.Hide();
    assert(!view.compositor.compositor_ && !view.compositor.ArxKeepsOccludedCompositor());
    assert(view.compositor.state_ == BrowserCompositorMac::HasNoCompositor && !view.compositor.host_.shown);
    view.Show();
    assert(view.compositor.compositor_ && view.compositor.created_ == 2);
  }
  {  // Hidden while showing: upstream's teardown, nothing kept.
    View view;
    view.Hide();
    assert(!view.compositor.compositor_ && !view.compositor.ArxKeepsOccludedCompositor());
  }
  {  // A parent layer clears the mark when it takes over.
    View view;
    view.WasOccluded();
    Layer parent;
    view.compositor.SetParentUiLayer(&parent);
    assert(!view.compositor.ArxKeepsOccludedCompositor() && !view.compositor.compositor_);
  }
  {  // Memory pressure drops every kept compositor, and only on real pressure.
    View first, second, showing;
    first.WasOccluded();
    second.WasOccluded();
    Pressure(base::MEMORY_PRESSURE_LEVEL_NONE);
    assert(first.compositor.ArxKeepsOccludedCompositor() && second.compositor.ArxKeepsOccludedCompositor());
    Pressure(base::MEMORY_PRESSURE_LEVEL_MODERATE);
    assert(!first.compositor.compositor_ && !second.compositor.compositor_);
    assert(!first.compositor.ArxKeepsOccludedCompositor() && !second.compositor.ArxKeepsOccludedCompositor());
    assert(showing.compositor.compositor_ && !showing.host_hidden);
    first.Show();
    assert(first.compositor.compositor_ && first.compositor.created_ == 2);
  }
  {  // Destroyed while kept: the compositor goes with the view.
    int destroyed = 0;
    {
      View view;
      view.WasOccluded();
      assert(view.compositor.compositor_);
      destroyed = view.compositor.destroyed_;
    }
    assert(destroyed == 0);
    assert(GetBrowserCompositors().empty());
    Pressure(base::MEMORY_PRESSURE_LEVEL_CRITICAL);
  }
}
"""


class OccludedFrameOverlayTests(unittest.TestCase):
    def test_apply_is_repeatable(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, overlay.patches())
            overlay.apply(root)
            first = snapshot(root)
            overlay.apply(root)
            self.assertEqual(first, snapshot(root))

    def test_changed_anchor_fails_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, [(relative, old.replace("(", "( "), new) for relative, old, new in overlay.patches()])
            with self.assertRaisesRegex(ValueError, "anchor changed"):
                overlay.apply(root)

    def test_anchors_are_upstream_text_only(self):
        for _, before, after in overlay.patches():
            self.assertNotIn("Arx", before)
            self.assertNotIn("arx_", before)
            self.assertIn("Arx", after)

    def test_kept_compositor_lifetime(self):
        hidden = inserted("void BrowserCompositorMac::SetRenderWidgetHostIsHidden(bool hidden) {\n")
        hidden = hidden.split("{\n", 1)[1]
        visible = inserted("void BrowserCompositorMac::SetViewVisible(bool visible) {\n")
        visible = visible[visible.index("void BrowserCompositorMac::ArxDropOccludedCompositor()"):]
        visible = visible[:visible.index("void BrowserCompositorMac::ArxLogOcclusion")]
        pressure = inserted("std::set<BrowserCompositorMac*>& GetBrowserCompositors() {\n")
        pressure = pressure[pressure.index("// Arx: drops every compositor"):]
        pressure = pressure.replace("class ArxOccludedCompositorPressure", "class BrowserCompositorMac;\nclass ArxOccludedCompositorPressure", 1)
        detached = inserted("  // The compositor is now detached.")
        detached = detached.split("state_ = HasNoCompositor;\n", 1)[1]
        hide = inserted("  browser_compositor_->SetViewVisible(is_visible_);\n  WasOccluded();\n")
        program = (HARNESS.replace("HIDDEN", hidden).replace("VISIBLE", visible)
                   .replace("DETACHED", detached).replace("HIDE", hide))
        # The pressure listener calls BrowserCompositorMac's methods, so it goes after the class.
        program = program.replace("PRESSURE\n", "")
        program = program.replace("using namespace content;", pressure_after(pressure) + "using namespace content;", 1)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "kept.cc"
            source.write_text(program)
            binary = root / "kept"
            subprocess.run(["xcrun", "clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror", str(source), "-o", str(binary)],
                           check=True, capture_output=True, timeout=60)
            subprocess.run([str(binary)], check=True, capture_output=True, timeout=10)

    def test_logging_is_behind_its_variable(self):
        source = inserted("std::set<BrowserCompositorMac*>& GetBrowserCompositors() {\n")
        self.assertIn('std::getenv("ARX_OCCLUSION_LOG")', source)
        log = inserted("void BrowserCompositorMac::SetViewVisible(bool visible) {\n")
        log = log[log.index("void BrowserCompositorMac::ArxLogOcclusion"):]
        self.assertIn("if (!ArxOcclusionLogging()) {\n    return;\n  }", log)
        self.assertIn("ca_context_id", log)
        self.assertIn("HasSavedFrame()", log)

    def test_the_overlay_is_applied_compiled_and_identifies_the_engine(self):
        engine = Path(__file__).parents[1] / "engine"
        self.assertIn("apply_occluded_frame(source)", (engine / "overlay.py").read_text())
        self.assertIn('"Scripts/engine/occluded_frame_overlay.py"', (engine / "artifact.py").read_text())
        build = (engine / "build.py").read_text()
        self.assertIn('"//content/browser/renderer_host/browser_compositor_view_mac.mm"', build)
        self.assertIn('"//content/browser/renderer_host/render_widget_host_view_mac.mm"', build)


def pressure_after(pressure):
    """The listener and its watcher, in content's namespace, after the class it calls."""
    pressure = pressure.replace("class BrowserCompositorMac;\n", "", 1)
    return "namespace content {\n" + pressure + "}\n"


if __name__ == "__main__":
    unittest.main()
