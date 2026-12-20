"""Page tones (DEV-1562): forced lightening beside forced darkening, each edit applied once."""

from pathlib import Path
import tempfile
import unittest

from Scripts.engine import dark_pages_overlay, overlay, page_tones_overlay

NATIVE = Path(__file__).resolve().parents[2] / "Packages/engine/Native"


def prepare(root, *overlays):
    """A tree holding every upstream line the overlays look for, each once."""
    written = set()
    for module in overlays:
        for relative, old, _ in module.patches():
            if (relative, old) in written:
                continue
            written.add((relative, old))
            path = root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("a") as stream:
                stream.write(old + "\n")


def texts(root, module):
    return {relative: (root / relative).read_text() for relative, _, _ in module.patches()}


def gray(lightness):
    """The sRGB gray, 0 to 255, of a CIE lightness."""
    y = ((lightness + 16) / 116) ** 3 if lightness > 8 else lightness / 903.3
    encoded = 12.92 * y if y <= 0.0031308 else 1.055 * y ** (1 / 2.4) - 0.055
    return encoded * 255


class PageTonesOverlayTests(unittest.TestCase):
    def test_every_edit_applies_once(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            first = texts(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            self.assertEqual(first, texts(root, page_tones_overlay))
            for relative, _, new in page_tones_overlay.patches():
                self.assertEqual(first[relative].count(new), 1, relative)

    def test_it_and_the_dark_pages_overlay_apply_once_on_the_files_they_share(self):
        """Both edit the style engine. Neither breaks up the other's inserted text, in either order."""
        for order in ((dark_pages_overlay, page_tones_overlay), (page_tones_overlay, dark_pages_overlay)):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prepare(root, dark_pages_overlay, page_tones_overlay)
                for module in order:
                    module.apply(root)
                first = {module: texts(root, module) for module in order}
                for module in order:
                    module.apply(root)
                for module in order:
                    self.assertEqual(first[module], texts(root, module), module.__name__)
                    for relative, _, new in module.patches():
                        self.assertEqual(first[module][relative].count(new), 1, (module.__name__, relative))

    def test_it_runs_after_the_dark_pages_overlay_and_is_part_of_the_engines_identity(self):
        source = Path(overlay.__file__).read_text()
        self.assertLess(source.index("apply_dark_pages(source)"), source.index("apply_page_tones(source)"))
        artifact = (Path(overlay.__file__).parent / "artifact.py").read_text()
        self.assertIn("Scripts/engine/page_tones_overlay.py", artifact)

    def test_a_lightened_document_drops_forced_darkening_and_forces_a_light_scheme(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            engine = (root / page_tones_overlay.STYLE_ENGINE).read_text()
            # Read from the page's settings: forced, with a light preferred scheme.
            self.assertIn("settings->GetForceDarkModeEnabled() &&\n      settings->GetPreferredColorScheme() ==\n"
                          "          mojom::blink::PreferredColorScheme::kLight;", engine)
            self.assertLess(engine.index("arx_force_light_enabled_ ="), engine.index("force_dark_mode_enabled_ = false;"))
            # A change restyles the document, and printing never lightens.
            self.assertIn("arx_force_light_enabled_ != old_arx_force_light_enabled) {", engine)
            self.assertEqual(engine.count("    arx_force_light_enabled_ = false;\n"), 1)

            style = (root / page_tones_overlay.COMPUTED_STYLE).read_text()
            block = style[style.index("if (arx_force_light && !has_only) {"):]
            self.assertLess(block.index("SetDarkColorScheme(false);"), block.index("return;"))
            self.assertLess(block.index("SetColorSchemeForced(true);"), block.index("return;"))
            # Both callers pass it, and painting asks only whether the scheme is forced.
            for name in (page_tones_overlay.STYLE_RESOLVER, page_tones_overlay.LONGHANDS):
                self.assertIn("ArxForceLightEnabled());", (root / name).read_text())
            self.assertIn("bool ForceDark() const { return ColorSchemeForced(); }",
                          (root / page_tones_overlay.COMPUTED_STYLE_H).read_text())

    def test_every_filter_takes_the_lightening_one_while_a_lightened_page_paints(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            for name, taken in ((page_tones_overlay.GRAPHICS_CONTEXT, "return &ArxLightModeFilter();"),
                                (page_tones_overlay.GRADIENT, "return ArxLightModeFilter();")):
                text = (root / name).read_text()
                self.assertLess(text.index("if (ArxLightensPaint()) {"), text.index(taken))
                self.assertLess(text.index(taken), text.index("if (!dark_mode_filter_) {"))
            view = (root / page_tones_overlay.FRAME_VIEW).read_text()
            self.assertIn("ArxLightenPaintScope arx_lighten_scope(", view)
            self.assertIn("background_source->Style().DarkColorScheme()", view)
            classifier = (root / page_tones_overlay.CLASSIFIER).read_text()
            # Mirrored: light foregrounds and dark backgrounds are the ones inverted.
            foreground = classifier.index("settings.foreground_brightness_threshold, 0);")
            background = classifier.index("settings.background_brightness_threshold, 0);")
            self.assertLess(foreground, classifier.index("InvertHighBrightnessColorsClassifier>("))
            self.assertLess(classifier.index("InvertHighBrightnessColorsClassifier>("), background)
            self.assertLess(background, classifier.index("InvertLowBrightnessColorsClassifier>("))

    def test_later_patches_go_on_top_of_a_tree_that_has_the_earlier_ones(self):
        """A built tree holds the patches of its day. The later ones find their lines outside that text."""
        faults = list(page_tones_overlay.lightening_faults())
        declared = list(page_tones_overlay.declared_dark())
        everything = list(page_tones_overlay.patches())
        # The first build had neither, the second everything but the last.
        for later in (faults + declared, declared):
            first = everything[:-len(later)]
            self.assertEqual(first + later, everything)
            for relative, old, new in later:
                for other, _, inserted in first:
                    if other == relative:
                        self.assertNotIn(old, inserted, relative)
                        self.assertNotIn(new, inserted, relative)
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                prepare(root, page_tones_overlay)
                for relative, old, new in first:
                    overlay.replace_once(root / relative, old, new)
                built = texts(root, page_tones_overlay)
                page_tones_overlay.apply(root)
                for relative, _, new in everything:
                    self.assertEqual((root / relative).read_text().count(new), 1, relative)
                # Nothing that build inserted is taken out or broken up.
                for relative, _, new in first:
                    self.assertEqual(built[relative].count(new), 1, relative)

    def test_a_darkened_page_is_forced_though_its_color_scheme_includes_dark(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            style = (root / page_tones_overlay.COMPUTED_STYLE).read_text()
            # Whatever the color-scheme lists, short of 'only', and only where darkening is forced:
            # keeping a page dark and both light tones force none.
            rule = "  if (force_dark && !has_only) {\n    forced_scheme = true;\n  }\n"
            self.assertEqual(style.count(rule), 1)
            self.assertNotIn("has_dark", rule)
            self.assertNotIn("arx_force_light", rule)
            # It settles the answer upstream worked out, after forced lightening has returned.
            self.assertLess(style.index("if (arx_force_light && !has_only) {"), style.index(rule))
            self.assertIn(rule + "  SetColorSchemeForced(forced_scheme);\n", style)
            self.assertEqual(style.count("SetColorSchemeForced(forced_scheme);"), 1)
        # The bridge forces darkening for that tone alone, with a dark preferred scheme.
        bridge = (NATIVE / "dark_pages_bridge.mm").read_text()
        darken = bridge[bridge.index("case PageTone::kDarken:"):bridge.index("case PageTone::kKeepDark:")]
        self.assertIn("forced = true;", darken)
        self.assertIn("Scheme::kDark", darken)

    def test_lightening_picks_its_own_images_and_keeps_its_answers_apart(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            tree = (root / page_tones_overlay.IMAGE_CLASSIFIER).read_text()
            # Darkening skips a light image on a transparent background; lightening skips the rest.
            self.assertIn("features.high_luminance_ratio > kFeatureHighLuminanceThreshold;\n"
                          "  if (arx_light_on_transparent != arx_lighten_) {", tree)
            self.assertNotIn("kFeatureHighLuminanceThreshold) {", tree)
            self.assertIn("explicit DarkModeImageClassifier(bool arx_lighten = false);",
                          (root / page_tones_overlay.IMAGE_CLASSIFIER_H).read_text())
            cache = (root / page_tones_overlay.IMAGE_CACHE_H).read_text()
            self.assertIn("DarkModeImageCache* ArxLightened() {", cache)
            self.assertLess(cache.index("cache_.clear();"), cache.index("arx_lightened_.reset();"))
            filter_text = (root / page_tones_overlay.FILTER).read_text()
            self.assertIn("std::make_unique<DarkModeImageClassifier>(settings.lighten);", filter_text)
            self.assertLess(filter_text.index("image->GetDarkModeImageCache();"),
                            filter_text.index("cache = cache->ArxLightened();"))

    def test_a_lightened_border_and_text_go_by_the_surface_and_shadows_stay(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prepare(root, page_tones_overlay)
            page_tones_overlay.apply(root)
            text = (root / page_tones_overlay.FILTER).read_text()
            rule = text[text.index("std::optional<SkColor4f> DarkModeFilter::ArxLightenOnSurface("):
                        text.index("bool DarkModeFilter::ShouldApplyToColor(")]
            # Only the lightening filter, and only borders and text.
            self.assertLess(rule.index("if (!immutable_.arx_lighten"), rule.index("switch (role) {"))
            self.assertIn("known ? !stays : ShouldApplyToColor(color, ElementRole::kBackground);", rule)
            self.assertIn("return stays ? std::make_optional(color) : std::nullopt;", rule)
            self.assertEqual(rule.count("case ElementRole::"), 2)
            # Both ways a color reaches the filter with its surface ask the rule first.
            self.assertLess(text.index("ArxLightenOnSurface(color, role, contrast_background)) {"),
                            text.index("  return AdjustDarkenColor(\n      InvertColorIfNeeded(color, role), role,"))
            self.assertLess(text.index("SkColor4f flags_color = flags.getColor4f();"),
                            text.index("ArxLightenOnSurface(flags_color, role, contrast_background)) {"))
            # Without a surface a border is no longer a foreground.
            self.assertIn("if (immutable_.arx_lighten && role == ElementRole::kBorder) {\n"
                          "    role = ElementRole::kBackground;", text)
            painter = (root / page_tones_overlay.BOX_PAINTER).read_text()
            self.assertLess(painter.index("if (ArxLightensPaint()) {\n    return resolved_shadow_color;"),
                            painter.index("return style.ForceDark()"))
            self.assertIn(page_tones_overlay.BUILDER_INCLUDE, painter)

    def test_the_darkened_ground_is_where_white_lands(self):
        """The lightness offset, the gray the filter snaps to and the fallback ground agree."""
        offset = float(page_tones_overlay.DARKEN_LIGHTNESS_OFFSET.rstrip("f"))
        ceiling = float(page_tones_overlay.DARKEN_LIGHTNESS_CEILING.rstrip("f"))
        white = gray(offset - 100)
        self.assertGreater(white, page_tones_overlay.DARK_GROUND)
        self.assertLess(white, page_tones_overlay.DARK_GROUND + 1)
        # Black text stops short of white, and still reads on that ground.
        text = gray(ceiling) / 255
        ground = page_tones_overlay.DARK_GROUND / 255
        linear = lambda value: value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4
        self.assertLess(gray(ceiling), 235)
        self.assertGreater((linear(text) + 0.05) / (linear(ground) + 0.05), 7)
        # A foreground is inverted only where the inversion makes it lighter.
        boundary = gray((offset) / 2)
        self.assertLessEqual(page_tones_overlay.DARKEN_FOREGROUND_UNDER, boundary + 1)
        self.assertGreater(page_tones_overlay.LIGHTEN_FOREGROUND_OVER, page_tones_overlay.LIGHTEN_BACKGROUND_UNDER)

    def test_the_bridge_exports_the_tones_beside_dark_pages(self):
        self.assertIn('"_ArxEngineSetPageTones"', Path(overlay.__file__).read_text())
        header = (NATIVE / "dark_pages_bridge.h").read_text()
        bridge = (NATIVE / "dark_pages_bridge.mm").read_text()
        engine = (NATIVE / "engine_bridge.mm").read_text()
        self.assertIn("bool ArxEngineSetPageTones(uint64_t page,", header)
        self.assertIn("bool ArxEngineSetPageTones(uint64_t page,", engine)
        # The app's numbers (ChromiumPageTone), in order.
        names = ["kOriginal = 0", "kDarken = 1", "kLighten = 2", "kKeepDark = 3", "kKeepLight = 4"]
        self.assertEqual(sorted(names, key=header.index), names)
        swift = (NATIVE.parent / "Sources/ChromiumEngine/ChromiumDarkPages.swift").read_text()
        for name in ("original = 0", "darken = 1", "lighten = 2", "keepDark = 3", "keepLight = 4"):
            self.assertIn("case " + name, swift)
        # Lightening is forced with a light scheme; the kept tones force nothing.
        lighten = bridge[bridge.index("case PageTone::kLighten:"):bridge.index("case PageTone::kKeepLight:")]
        self.assertIn("forced = true;", lighten)
        self.assertIn("Scheme::kLight", lighten)
        keep = bridge[bridge.index("case PageTone::kKeepDark:"):bridge.index("case PageTone::kLighten:")]
        self.assertNotIn("forced = true;", keep)
        # The older call still works on the same data: off sites first, so they win.
        self.assertIn("SetPageTones(contents, enabled ? PageTone::kDarken : PageTone::kOriginal,", bridge)


if __name__ == "__main__":
    unittest.main()
