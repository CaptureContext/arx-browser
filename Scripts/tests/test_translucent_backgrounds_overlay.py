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

    def helpers(self):
        return (self.applied() / overlay.HELPERS).read_text()

    def test_every_resolution_scales_the_background_after_the_cache(self):
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        # The helpers come in with an include; the uncacheable adjustment calls them first.
        include = source.index(overlay.HELPERS_INCLUDE)
        call = source.index("  if (const float factor = ArxTranslucentBackgroundFactorFor(")
        self.assertLess(include, call)
        self.assertLess(source.index("    const ComputedStyle* parent_style) {\n"), call)
        self.assertLess(call, source.index("  // Elements are almost never view transition scopes"))
        self.assertNotIn("float ArxTranslucentBackgroundFactor(", source)
        self.assertIn('"resolver/arx_translucent_backgrounds.h",', (self.applied() / overlay.CSS_BUILD).read_text())

    def test_a_tree_patched_on_13_december_loses_the_old_helpers(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        prepare(root)
        path = root / overlay.STYLE_ADJUSTER
        path.write_text(path.read_text() + overlay.ROUND_1_ADJUSTMENT + overlay.UNCACHEABLE + overlay.BODY)
        # As the 13 Dec version left it: its helpers and its call, which is unchanged.
        path.write_text(path.read_text().replace(overlay.BODY, overlay.BODY.replace(
            "  // Elements", overlay.CALL + "  // Elements"), 1))
        overlay.apply(root)
        source = path.read_text()
        self.assertNotIn(overlay.ROUND_1_ADJUSTMENT, source)
        self.assertEqual(source.count(overlay.CALL), 1)
        self.assertEqual(source.count(overlay.HELPERS_INCLUDE), 1)
        self.assertEqual(source.count(overlay.UNCACHEABLE), 1)

    def test_alpha_is_multiplied_not_set(self):
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        self.assertIn("builder.SetBackgroundColor(*color);", source)
        self.assertIn("builder.SetInternalVisitedBackgroundColor(*color);", source)
        helpers = self.helpers()
        self.assertIn("scaled.SetAlpha(scaled.Alpha() * factor);", helpers)
        # currentcolor, unresolved color functions and system colors stay.
        self.assertIn("if (!color.IsAbsoluteColor() || color.IsSystemColorIncludingDeprecated()) {", helpers)

    def test_max_factors(self):
        # Max, 13 Dec 2026: html and body 5%, headers 40%, everything else 25%.
        self.assertEqual((overlay.ROOT_FACTOR, overlay.HEADER_FACTOR, overlay.OTHER_FACTOR), (0.05, 0.40, 0.25))
        helpers = self.helpers()
        self.assertIn("&element == document.body())) {\n    return 0.05f;", helpers)
        for header in ("EPosition::kFixed", "EPosition::kSticky", "html_names::kHeaderTag",
                       "html_names::kNavTag", 'role == "banner"', 'role == "navigation"'):
            self.assertIn(header, helpers)

    def test_controls_and_overlays_keep_their_own_color(self):
        # Max, 14 Dec 2026: buttons, controls and sheets stay as the site drew them.
        helpers = self.helpers()
        for tag in overlay.CONTROL_TAGS:
            self.assertIn(f"html_names::k{tag.capitalize()}Tag", helpers)
        for role in overlay.CONTROL_ROLES + overlay.OVERLAY_ROLES:
            self.assertIn(f'"{role}"', helpers)
        for overlay_markup in ("element.IsInTopLayer()", "html_names::kDialogTag", "html_names::kPopoverAttr",
                               '"details-menu"', 'html_names::kAriaModalAttr) == "true"'):
            self.assertIn(overlay_markup, helpers)
        # Inside one too: a walk up the flat tree to the body.
        self.assertIn("current = FlatTreeTraversal::ParentElement(*current)", helpers)
        self.assertIn("ArxKeepsOwnBackground(builder, element, is_pseudo_element) ||", helpers)
        self.assertIn("    return 1;\n  }\n  if (is_pseudo_element) {", helpers)

    def test_floating_boxes_keep_and_bars_fade_like_headers(self):
        self.assertEqual(overlay.OVERLAY_Z_INDEX, 10)
        helpers = self.helpers()
        self.assertIn("!style.HasAutoZIndex() && style.ZIndex() >= 10;", helpers)
        self.assertIn("return across != down || !raised ? ArxBox::kBar : ArxBox::kFloating;", helpers)
        self.assertIn("case EPosition::kAbsolute:\n      return raised ? ArxBox::kFloating : ArxBox::kInFlow;", helpers)

    def test_a_link_styled_as_a_button_keeps(self):
        helpers = self.helpers()
        self.assertIn("return builder.IsOriginalDisplayInlineType() &&", helpers)
        self.assertIn("(ArxIsEmbed(element) || ArxLooksLikeButton(builder, element))", helpers)

    def test_only_the_main_frame_scales_and_embeds_keep(self):
        # Max, 14 Dec 2026: "iFrames should probably be ignored by default".
        helpers = self.helpers()
        self.assertIn("if (!frame || !frame->IsOutermostMainFrame()) {\n    return 1;", helpers)
        for tag in ("kIFrameTag", "kFrameTag", "kEmbedTag", "kObjectTag", "kFencedframeTag"):
            self.assertIn(f"html_names::{tag}", helpers)
        self.assertIn("(ArxIsEmbed(element) || ArxLooksLikeButton(builder, element))", helpers)

    def test_only_sites_and_never_printing(self):
        source = self.helpers()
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
