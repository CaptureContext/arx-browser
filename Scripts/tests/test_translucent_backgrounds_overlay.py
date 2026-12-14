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
        self.assertIn("if (is_root) {\n    return 0.05f;", helpers)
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
        self.assertIn("(ArxIsEmbed(element) || ArxLooksLikeButton(builder, element))))) {\n    return 1;", helpers)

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

    def page(self):
        return (self.applied() / overlay.PAGE).read_text()

    def test_sites_detect_the_mode_with_a_media_feature(self):
        # DEV-1556: @media (-arx-transparent-page) matches while Arx shows the page transparent.
        root = self.applied()
        self.assertEqual(overlay.MEDIA_FEATURE, "-arx-transparent-page")
        self.assertIn('    "-webkit-transform-3d",\n    // Arx (DEV-1556): matches while Arx shows the page transparent.\n'
                      '    "-arx-transparent-page",\n', (root / overlay.MEDIA_FEATURE_NAMES).read_text())
        # Allowed without a value, the only form it takes.
        self.assertIn("feature == media_feature_names::kArxTransparentPageMediaFeature ||",
                      (root / overlay.MEDIA_QUERY_PARSER).read_text())
        evaluator = (root / overlay.MEDIA_QUERY_EVALUATOR).read_text()
        self.assertIn(overlay.PAGE_INCLUDE, evaluator)
        self.assertLess(evaluator.index("static bool ArxTransparentPageMediaFeatureEval("),
                        evaluator.index(overlay.TRANSFORM_3D_EVAL))
        self.assertIn("return !value.IsValid() && document && ArxIsTransparentPage(*document);", evaluator)
        self.assertIn('"arx_transparent_page.h",', (root / overlay.CSS_BUILD).read_text())

    def test_the_media_feature_and_the_factors_agree_on_the_page(self):
        page = self.page()
        self.assertIn("inline bool ArxIsTransparentPage(const Document& document) {", page)
        self.assertIn("if (!frame || !frame->IsOutermostMainFrame()) {\n    return false;", page)
        self.assertIn("return !document.Printing() && !document.InForcedColorsMode() &&", page)
        self.assertIn("if (!ArxIsTransparentPage(element.GetDocument())) {\n    return 1;", self.helpers())

    def test_a_site_declares_its_mode_and_factors_with_custom_properties(self):
        self.assertEqual((overlay.MODE_PROPERTY, overlay.FACTOR_PROPERTY),
                         ("--arx-transparent-mode", "--arx-transparent-factor"))
        page = self.page()
        # A number, a percentage or none (1), clamped to 0...1.
        self.assertIn('if (EqualIgnoringAsciiCase(text, "none")) {\n    return 1;', page)
        self.assertIn("const bool percentage = text.ends_with('%');", page)
        self.assertIn("return std::clamp(value, 0.0f, 1.0f);", page)
        self.assertIn('ArxTransparentProperty(style, "--arx-transparent-mode"),\n                                "manual");', page)
        helpers = self.helpers()
        # Declared on the element itself, it wins over every rule; inherited, it gives way to
        # controls and overlays; manual turns the automatic factors off.
        own = helpers.index("      return *declared;\n    }\n  }\n")
        keeps = helpers.index("ArxKeepsOwnBackground(builder, element, is_pseudo_element) ||\n")
        inherited = helpers.index("  if (declared) {\n    return *declared;\n  }\n")
        manual = helpers.index("  if (ArxTransparentModeIsManual(builder)) {\n    return 1;\n  }\n")
        automatic = helpers.index("  if (is_root) {\n    return 0.05f;")
        self.assertLess(own, keeps)
        self.assertLess(keeps, inherited)
        self.assertLess(inherited, manual)
        self.assertLess(manual, automatic)
        self.assertIn('ArxTransparentProperty(*inherited, "--arx-transparent-factor") !=\n            declared_text', helpers)

    def test_a_site_kept_opaque_fades_nothing(self):
        # Round 3: a page look of Dark or Light sets the mode to off, before any declared factor.
        self.assertIn('ArxTransparentProperty(style, "--arx-transparent-mode"),\n                                "off");', self.page())
        helpers = self.helpers()
        off = helpers.index("  if (ArxTransparentModeIsOff(builder)) {\n    return 1;\n  }\n")
        declared = helpers.index('ArxTransparentProperty(builder, "--arx-transparent-factor")')
        self.assertLess(off, declared)

    def test_faint_bars_and_floating_boxes_blur_what_is_behind_them(self):
        # Max, 14 Dec 2026: "if we use transparent, it's a good idea to add blurs".
        self.assertEqual(overlay.BLUR_PROPERTY, "--arx-transparent-blur")
        page = self.page()
        self.assertIn("return radius ? std::clamp(*radius, 0.0f, 64.0f) : 0;", page)
        self.assertIn('if (text.ends_with("px")) {', page)
        helpers = self.helpers()
        for condition in ("radius <= 0 || builder.HasBackdropFilter() ||",
                          "background.GetColor().IsFullyTransparent() ||",
                          "    case EPosition::kSticky:\n    case EPosition::kFixed:\n    case EPosition::kAbsolute:\n      return true;",
                          "element_or_pseudo_element) >= 1 ||",
                          "ArxHasBackdropFilterAbove(element, is_pseudo_element)) {",
                          "if (style && style->HasBackdropFilter()) {",
                          "MakeGarbageCollected<BlurFilterOperation>(Length::Fixed(radius))"):
            self.assertIn(condition, helpers)
        source = (self.applied() / overlay.STYLE_ADJUSTER).read_text()
        # After the factor, so it sees the faint color; on an upstream anchor outside its block.
        factor = source.index("  if (const float factor = ArxTranslucentBackgroundFactorFor(")
        blur = source.index("  if (const float blur = ArxTranslucentBackgroundBlurFor(")
        self.assertLess(factor, blur)
        self.assertEqual(source.index(overlay.BLUR_CALL) + len(overlay.BLUR_CALL), source.index(overlay.BLUR_ANCHOR))
        self.assertIn("builder.SetBackdropFilter(ArxBlurFilter(blur));", source)
        self.assertEqual(source.count("ArxTranslucentBackgroundBlurFor("), 1)

    def test_the_first_box_that_paints_inside_a_panel_blurs(self):
        # Round 4, 14 Dec 2026: Railway's panel and toolbar paint their backgrounds on an in-flow
        # child of the positioned box, and a layout can raise a panel with a z-index alone.
        helpers = self.helpers()
        self.assertIn(f"depth < {overlay.PAINTER_DEPTH};", helpers)
        self.assertIn("if (!style || style->HasBackground()) {\n      return false;", helpers)
        self.assertIn("(ArxSitsOver(*style) && !ArxCoversPage(*style))", helpers)
        self.assertIn("return across && down;", helpers)
        self.assertIn("ArxPaintsInsideOver(element, is_pseudo_element);", helpers)
        styles = (ROOT / "Packages/engine/Sources/ElementPicker/TransparentPageStyles.swift").read_text()
        self.assertIn(f"public static let painterDepth: Int = {overlay.PAINTER_DEPTH}", styles)

    def test_a_grid_or_flex_item_raised_by_a_z_index_sits_over(self):
        # Round 5, Max's chain from Railway's side panel: the pane is a static grid item with
        # z-index 30, the painter a static row inside it, the wrapper relative with inset 0.
        helpers = self.helpers()
        sits = helpers[helpers.index("bool ArxSitsOver(const Style& style) {"):]
        sits = sits[:sits.index("\n}\n") + 3]
        self.assertIn("    default:\n      return style.AllowsZIndex() && !style.HasAutoZIndex();", sits)
        self.assertNotIn("kRelative", sits)
        # Blink sets AllowsZIndex for positioned boxes and grid and flex items in
        # AdjustComputedStyle, which runs before the uncacheable adjustment that holds the blur.
        self.assertIn("RunUncacheableStyleAdjustment", overlay.UNCACHEABLE)

    def test_small_solid_shapes_keep_their_own_color(self):
        # Round 7: GitHub's language dots are empty 12-pixel round spans with an inline color,
        # its language bar an 8-pixel track of colored segments. Both sides at most 32 pixels, or
        # a fixed height of at most 12, the element's own or its parent's, keeps the color.
        helpers = self.helpers()
        swatch = helpers[helpers.index("inline bool ArxIsSwatch("):]
        swatch = swatch[:swatch.index("\n}\n") + 3]
        self.assertEqual((overlay.SWATCH_SIZE, overlay.STRIP_HEIGHT), (32, 12))
        self.assertIn("ArxFixedAtMost(builder.Width(), 32, zoom) &&\n      ArxFixedAtMost(builder.Height(), 32, zoom)", swatch)
        self.assertIn("ArxFixedAtMost(builder.Height(), 12, zoom)", swatch)
        self.assertIn("ArxFixedAtMost(parent->Height(), 12,", swatch)
        self.assertIn("length.IsFixed() && length.Pixels() > 0", helpers)
        factor = helpers[helpers.index("inline float ArxTranslucentBackgroundFactor("):]
        factor = factor[:factor.index("\n}\n")]
        # Not for the root or body, and a factor the element declares itself still wins.
        self.assertLess(factor.index("if (declared) {"), factor.index("ArxIsSwatch(builder, element, is_pseudo_element)"))
        self.assertLess(factor.index("if (!is_root &&"), factor.index("ArxIsSwatch(builder, element, is_pseudo_element)"))

    def test_the_blur_limit_matches_the_app(self):
        styles = (ROOT / "Packages/engine/Sources/ElementPicker/BoostStyles.swift").read_text()
        self.assertIn(f"public static let maximumBlur: Double = {overlay.MAXIMUM_BLUR}", styles)
        self.assertIn('public static let blurProperty: String = "--arx-transparent-blur"', styles)

    def test_only_the_main_frame_scales_and_embeds_keep(self):
        # Max, 14 Dec 2026: "iFrames should probably be ignored by default".
        helpers = self.helpers()
        self.assertIn("if (!frame || !frame->IsOutermostMainFrame()) {\n    return false;", self.page())
        for tag in ("kIFrameTag", "kFrameTag", "kEmbedTag", "kObjectTag", "kFencedframeTag"):
            self.assertIn(f"html_names::{tag}", helpers)
        self.assertIn("(ArxIsEmbed(element) || ArxLooksLikeButton(builder, element))", helpers)

    def test_only_sites_and_never_printing(self):
        source = self.page()
        self.assertIn("return !document.Printing() && !document.InForcedColorsMode() &&\n"
                      "         (url.ProtocolIsInHttpFamily() || url.IsLocalFile());", source)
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
