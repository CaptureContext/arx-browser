"""Pages paint their background colors fainter by a factor of their own alpha, behind a Blink
feature the engine turns on for ARX_TRANSPARENT_PAGES (DEV-1505)."""

from pathlib import Path
import tempfile
import unittest

from Scripts.engine import translucent_backgrounds_overlay as overlay

ROOT = Path(__file__).resolve().parents[2]


def prepare(root):
    for relative, old, _ in overlay.patches():
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        if old not in (path.read_text() if path.exists() else ""):
            with path.open("a") as stream:
                stream.write(old + "\n")


def snapshot(root):
    return {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}


class TranslucentBackgroundsOverlayTests(unittest.TestCase):
    def applied(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        prepare(root)
        overlay.apply(root)
        return root

    def test_apply_is_repeatable(self):
        root = self.applied()
        first = snapshot(root)
        overlay.apply(root)
        self.assertEqual(first, snapshot(root))

    def test_the_feature_is_declared_and_off_by_default(self):
        root = self.applied()
        self.assertIn("BLINK_COMMON_EXPORT BASE_DECLARE_FEATURE(kArxTranslucentBackgrounds);",
                      (root / overlay.FEATURES_HEADER).read_text())
        self.assertIn("BASE_FEATURE(kArxTranslucentBackgrounds, base::FEATURE_DISABLED_BY_DEFAULT);",
                      (root / overlay.FEATURES_SOURCE).read_text())

    def test_every_resolution_scales_the_background_after_the_cache(self):
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        # Defined before the uncacheable adjustment, which calls it first.
        definition = source.index("float ArxTranslucentBackgroundFactorFor(")
        uncacheable = source.index("void StyleAdjuster::RunUncacheableStyleAdjustment(")
        call = source.index("  if (const float factor = ArxTranslucentBackgroundFactorFor(")
        self.assertLess(definition, uncacheable)
        self.assertLess(uncacheable, call)
        self.assertLess(call, source.index("  // Elements are almost never view transition scopes"))

    def test_alpha_is_multiplied_not_set(self):
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        self.assertIn("scaled.SetAlpha(scaled.Alpha() * factor);", source)
        self.assertIn("builder.SetBackgroundColor(*color);", source)
        self.assertIn("builder.SetInternalVisitedBackgroundColor(*color);", source)
        # currentcolor, unresolved color functions and system colors stay.
        self.assertIn("if (!color.IsAbsoluteColor() || color.IsSystemColorIncludingDeprecated()) {", source)

    def test_max_factors(self):
        # Max, 13 Dec 2026: html and body 5%, headers 40%, everything else 25%.
        self.assertEqual((overlay.ROOT_FACTOR, overlay.HEADER_FACTOR, overlay.OTHER_FACTOR), (0.05, 0.40, 0.25))
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        self.assertIn("document.documentElement() || &element == document.body()) {\n    return 0.05f;", source)
        for header in ("EPosition::kFixed", "EPosition::kSticky", "html_names::kHeaderTag",
                       "html_names::kNavTag", 'role == "banner"', 'role == "navigation"'):
            self.assertIn(header, source)

    def test_only_sites_and_never_printing(self):
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        self.assertIn("if (document.Printing() || document.InForcedColorsMode() ||\n"
                      "      !(url.ProtocolIsInHttpFamily() || url.IsLocalFile())) {", source)
        self.assertIn("base::FeatureList::IsEnabled(features::kArxTranslucentBackgrounds)", source)

    def test_the_engine_turns_it_on_for_the_flag(self):
        bridge = (ROOT / "Packages/engine/Native/engine_bridge.mm").read_text()
        self.assertIn('if (FeatureFlag("ARX_TRANSPARENT_PAGES") == "on") {\n'
                      '    AppendFeatures(arguments, "--enable-features=", "ArxTranslucentBackgrounds");', bridge)

    def test_it_is_applied_with_the_other_overlays(self):
        text = (ROOT / "Scripts/engine/overlay.py").read_text()
        self.assertIn("from .translucent_backgrounds_overlay import apply as apply_translucent_backgrounds", text)
        self.assertLess(text.index("apply_translucent_backgrounds(source)"), text.index("apply_branding(source)"))


if __name__ == "__main__":
    unittest.main()
