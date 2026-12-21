"""Page tones (DEV-1562): forced lightening, and a gentler forced darkening.

`Native/dark_pages_bridge.mm` gives each Arx page a tone. Four of the five need
nothing from Blink beyond the preferred color scheme and upstream's forced
darkening. The fifth, lightening a page that only draws itself dark, has no
upstream counterpart, so this overlay adds it as the mirror of forced
darkening, on the same paths.

How a page is told to lighten. The bridge sends forced darkening together with
a light preferred color scheme. Upstream reads that pair as WebView's
FORCE_DARK_ONLY, which no Mac build sends, so Arx's Blink reads it as
lightening. It is two existing web preferences, so nothing is added to the
mojom, and a page's frames in other processes get it with the rest.

- `StyleEngine::UpdateColorScheme` turns the pair into `arx_force_light_enabled_`
  and drops forced darkening for that document.
- `ComputedStyleBuilder::SetUsedColorScheme` gives an element of such a
  document a light used color scheme marked forced, unless its `color-scheme`
  says `only`, the same opt-out forced darkening has. Upstream never marks a
  light scheme forced, so `ComputedStyle::ForceDark()` becomes "the scheme is
  forced", and every paint call that asked it now runs for both directions.
- The direction is not in those calls. `LocalFrameView::PaintTree` holds an
  `ArxLightenPaintScope` while it paints a lightened page, and the three places
  that make a `DarkModeFilter` (`GraphicsContext`, `Gradient`, `LocalFrameView`)
  take the lightening filter while it is held. A nested paint, an SVG image
  drawn by the page, keeps the page's direction. A paint outside the scope
  falls back to the darkening filter, which leaves a dark page's colors as they
  are.
- The lightening filter inverts light foregrounds (brightness over 127) and
  dark backgrounds (under 90), with lightness mapped `L' = 100 - L`, so dark
  surfaces that differ by a few points stay apart instead of all turning white.
  `LocalFrameView::DocumentBackgroundColor` picks the filter from the root's
  style, so the page's reported ground is right outside paint too.

What lightening does differently from a plain mirror, each seen on a build:

- Images. Upstream's classifier leaves a light image on a transparent
  background alone, since inverting it would lose it on a dark ground, and
  inverts a dark one. Lightening reads that the other way round, and inverts
  nothing else: only such a light image would be lost on a light ground. An
  image keeps what each direction decided for it apart
  (`DarkModeImageCache::ArxLightened`), since a page of each can draw it.
- Borders. Upstream treats a border as a foreground and then tones it down
  against a dark ground. A lightened border goes by the surface under it, the
  element's own background: where that turns light the border's lightness is
  mirrored, so a faint edge stays faint and a white outline turns dark with
  its text; where it stays, the border stays. An element with no background of
  its own says nothing about the surface, and then only a dark border is
  mirrored.
- Text on a surface that stays as it is, a colored button, stays too. Its
  element has to carry the background itself; a label inside a child of the
  button is still inverted.
- Box shadows stay. They are dark on a dark page too, and the rule for
  backgrounds would turn them white.

A gentler darkening, measured against Safari 27.3's Adaptive Dark Mode on
`Scripts/site_appearance` (`.agents/research/site-appearance.md`):

- A foreground is inverted only under brightness 128, down from 150. The LAB
  inversion maps lightness L to about 110 - L, so a foreground above L 55 came
  out darker, which never helps on a dark ground: muted text on a page that is
  already dark, syntax colors in a dark code block.
- White becomes `#1f1f1f`, not `#121212`, and inverted text stops at L 90, so
  black text becomes about `#e2e2e2`, not white.

The four numbers are named constants here, to tune after looking at a build.

A page that says it supports dark is darkened too. Upstream gives an element
whose `color-scheme` includes dark a dark used scheme that isn't forced, and so
leaves it to its own dark theme. A page can declare `light dark` and style
itself light only, and then stayed light under Dark: Arx measures it light
and asks Blink to darken it, and Blink didn't.
`SetUsedColorScheme` now marks the scheme forced for every element of a
darkened document but one whose `color-scheme` says `only`. The element keeps
its dark used scheme, so its system colors and `light-dark()` values are the
dark ones, and the filter leaves dark surfaces and light text alone: a real
dark theme is drawn nearly as it was, a light button on it darkened and a
dark icon inverted. That is for the moment before Arx measures such a page as
dark and stops asking; a page with a `prefers-color-scheme` theme never gets
here (`dark_pages_overlay`). Keeping a page dark, and both light tones, force
no darkening and are untouched.

A page with dark rules that stays light is darkened once Arx has measured it.
`dark_pages_overlay` takes any `prefers-color-scheme: dark` rule that applies
for a dark theme and drops the forcing for that document. Gmail's stylesheet
has two, one for an icon's fill and one for spelling marks, so it stayed light
under Dark with nothing darkening it. The rule is a guess made before anyone
has looked at the page, and it stays for that moment, so a real dark theme
never flashes through the filter. The app looks: when it measures the page
light with the dark scheme applied, it asks for `PageTone::kDarkenDrawnLight`,
which the bridge sends as forced darkening and a dark preferred scheme with a
light root scrollbar scheme, and `StyleEngine::UpdateColorScheme` then keeps
the forcing for every document of the page. Three existing web preferences
again, so nothing is added to the mojom. The scrollbar scheme only chooses the
root scrollbars of a page with no `color-scheme`, and only when it is dark; a
forced document's root has a dark used scheme, which its scrollbars take
otherwise, so no scrollbar changes. That preference alone changing now
updates the color scheme (`settings.json5`).

Applies after `dark_pages_overlay`. Every anchor is an upstream line, and where
that overlay inserts after a line this one inserts before it, so each still
applies once on a tree that has the other.
"""
from .overlay import replace_once

GRAPHICS = "third_party/blink/renderer/platform/graphics/"
SETTINGS_H = GRAPHICS + "dark_mode_settings.h"
BLINK_SETTINGS = "third_party/blink/renderer/core/frame/settings.json5"
BUILDER_H = GRAPHICS + "dark_mode_settings_builder.h"
BUILDER = GRAPHICS + "dark_mode_settings_builder.cc"
CLASSIFIER = GRAPHICS + "dark_mode_color_classifier.cc"
COLOR_FILTER_H = GRAPHICS + "dark_mode_color_filter.h"
COLOR_FILTER = GRAPHICS + "dark_mode_color_filter.cc"
FILTER_H = GRAPHICS + "dark_mode_filter.h"
FILTER = GRAPHICS + "dark_mode_filter.cc"
IMAGE_CLASSIFIER_H = GRAPHICS + "dark_mode_image_classifier.h"
IMAGE_CLASSIFIER = GRAPHICS + "dark_mode_image_classifier.cc"
IMAGE_CACHE_H = GRAPHICS + "dark_mode_image_cache.h"
GRAPHICS_CONTEXT = GRAPHICS + "graphics_context.cc"
GRADIENT = GRAPHICS + "gradient.cc"
FRAME_VIEW = "third_party/blink/renderer/core/frame/local_frame_view.cc"
COMPUTED_STYLE_H = "third_party/blink/renderer/core/style/computed_style.h"
COMPUTED_STYLE = "third_party/blink/renderer/core/style/computed_style.cc"
STYLE_ENGINE_H = "third_party/blink/renderer/core/css/style_engine.h"
STYLE_ENGINE = "third_party/blink/renderer/core/css/style_engine.cc"
STYLE_RESOLVER = "third_party/blink/renderer/core/css/resolver/style_resolver.cc"
LONGHANDS = "third_party/blink/renderer/core/css/properties/longhands/longhands_custom.cc"
BOX_PAINTER = "third_party/blink/renderer/core/paint/box_painter_base.cc"

# Darkening: a foreground is inverted under this brightness (upstream: 150).
DARKEN_FOREGROUND_UNDER = 128
# Darkening: L' = min(OFFSET - L, CEILING) (upstream: 110 and 100). White lands
# on gray 31, #1f1f1f, and near-whites are drawn to it as upstream draws them
# to #121212.
DARKEN_LIGHTNESS_OFFSET = "112.0f"
DARKEN_LIGHTNESS_CEILING = "90.0f"
DARK_GROUND = 0x1F
# Lightening: a foreground is inverted over, a background under.
LIGHTEN_FOREGROUND_OVER = 127
LIGHTEN_BACKGROUND_UNDER = 90

BUILDER_INCLUDE = '#include "third_party/blink/renderer/platform/graphics/dark_mode_settings_builder.h"\n'
FILTER_INCLUDE = '#include "third_party/blink/renderer/platform/graphics/dark_mode_filter.h"\n'

LIGHTENED = """  // Arx (DEV-1562): a lightened page's paint takes the lightening filter.
  if (ArxLightensPaint()) {
    return %sArxLightModeFilter();
  }
"""


def patches():
    # The settings: a direction, and the lightening pair of thresholds.
    yield SETTINGS_H, "  int background_brightness_threshold = 0;\n};\n", """  int background_brightness_threshold = 0;

  // Arx (DEV-1562): the filter lightens instead. Both thresholds then read the
  // other way round: a foreground brighter than its threshold is inverted, and
  // a background darker than its own.
  bool lighten = false;
};
"""
    yield BUILDER_H, "PLATFORM_EXPORT const DarkModeSettings& GetCurrentDarkModeSettings();\n", \
        """PLATFORM_EXPORT const DarkModeSettings& GetCurrentDarkModeSettings();

// Arx (DEV-1562, page_tones_overlay.py): the settings of forced lightening.
PLATFORM_EXPORT const DarkModeSettings& ArxLightModeSettings();

// Whether this thread is painting a lightened page.
PLATFORM_EXPORT bool ArxLightensPaint();

// Held while a page is painted. The outermost decides: a paint nested in it,
// an SVG image the page draws, keeps the page's direction.
class PLATFORM_EXPORT ArxLightenPaintScope {
 public:
  explicit ArxLightenPaintScope(bool lightens);
  ~ArxLightenPaintScope();

  ArxLightenPaintScope(const ArxLightenPaintScope&) = delete;
  ArxLightenPaintScope& operator=(const ArxLightenPaintScope&) = delete;
};
"""
    yield BUILDER, "const constexpr int kDefaultForegroundBrightnessThreshold = 150;\n", \
        f"""// Arx (DEV-1562): upstream's 150 inverted foregrounds that came out darker.
const constexpr int kDefaultForegroundBrightnessThreshold = {DARKEN_FOREGROUND_UNDER};
// Lightening: a foreground brighter than the first is inverted, and a
// background darker than the second.
const constexpr int kArxLightenForegroundBrightnessThreshold = {LIGHTEN_FOREGROUND_OVER};
const constexpr int kArxLightenBackgroundBrightnessThreshold = {LIGHTEN_BACKGROUND_UNDER};

constinit thread_local bool arx_lightens_paint = false;
constinit thread_local int arx_paint_depth = 0;
"""
    yield BUILDER, """const DarkModeSettings& GetCurrentDarkModeSettings() {
  static DarkModeSettings settings = BuildDarkModeSettings();
  return settings;
}
""", """const DarkModeSettings& GetCurrentDarkModeSettings() {
  static DarkModeSettings settings = BuildDarkModeSettings();
  return settings;
}

// Arx (DEV-1562).
const DarkModeSettings& ArxLightModeSettings() {
  static DarkModeSettings settings = [] {
    DarkModeSettings light;
    light.lighten = true;
    light.foreground_brightness_threshold =
        kArxLightenForegroundBrightnessThreshold;
    light.background_brightness_threshold =
        kArxLightenBackgroundBrightnessThreshold;
    return light;
  }();
  return settings;
}

bool ArxLightensPaint() {
  return arx_lightens_paint;
}

ArxLightenPaintScope::ArxLightenPaintScope(bool lightens) {
  if (arx_paint_depth++ == 0) {
    arx_lightens_paint = lightens;
  }
}

ArxLightenPaintScope::~ArxLightenPaintScope() {
  if (--arx_paint_depth == 0) {
    arx_lightens_paint = false;
  }
}
"""

    # The classifiers, mirrored.
    yield CLASSIFIER, "  DCHECK_GE(settings.foreground_brightness_threshold, 0);\n", \
        """  DCHECK_GE(settings.foreground_brightness_threshold, 0);

  // Arx (DEV-1562): lightening inverts the light foregrounds.
  if (settings.lighten) {
    return std::make_unique<InvertHighBrightnessColorsClassifier>(
        settings.foreground_brightness_threshold);
  }
"""
    yield CLASSIFIER, "  DCHECK_GE(settings.background_brightness_threshold, 0);\n", \
        """  DCHECK_GE(settings.background_brightness_threshold, 0);

  // Arx (DEV-1562): lightening inverts the dark backgrounds.
  if (settings.lighten) {
    return std::make_unique<InvertLowBrightnessColorsClassifier>(
        settings.background_brightness_threshold);
  }
"""

    # The color mapping, per direction.
    yield COLOR_FILTER_H, "  static std::unique_ptr<DarkModeColorFilter> Create();\n", \
        "  // Arx (DEV-1562): `lighten` maps lightness for forced lightening.\n" \
        "  static std::unique_ptr<DarkModeColorFilter> Create(bool lighten = false);\n"
    yield COLOR_FILTER, "  LABColorFilter() : transformer_(lab::DarkModeSRGBLABTransformer()) {\n", \
        "  explicit LABColorFilter(bool lighten)\n" \
        "      : lighten_(lighten), transformer_(lab::DarkModeSRGBLABTransformer()) {\n"
    yield COLOR_FILTER, "    lab.x = std::min(110.0f - lab.x, 100.0f);\n", \
        f"""    // Arx (DEV-1562): lightening keeps dark surfaces apart, so nothing is
    // offset or clamped. Darkening lands white on #1f1f1f and stops inverted
    // text short of white; upstream's 110 and 100 gave #121212 and white.
    lab.x = lighten_ ? std::max(100.0f - lab.x, 0.0f)
                     : std::min({DARKEN_LIGHTNESS_OFFSET} - lab.x, {DARKEN_LIGHTNESS_CEILING});
"""
    yield COLOR_FILTER, """    static const float kBrightnessThreshold = 32.0f / 255.0f;
    static const float kAdjustedBrightness = 18.0f / 255.0f;
""", f"""    // Arx (DEV-1562): the ground is #1f1f1f (upstream: 32 and 18, #121212).
    static const float kBrightnessThreshold = {DARK_GROUND + 7}.0f / 255.0f;
    static const float kAdjustedBrightness = {DARK_GROUND}.0f / 255.0f;
"""
    yield COLOR_FILTER, """  const lab::DarkModeSRGBLABTransformer transformer_;
  sk_sp<cc::ColorFilter> filter_;
};
""", """  const bool lighten_;
  const lab::DarkModeSRGBLABTransformer transformer_;
  sk_sp<cc::ColorFilter> filter_;
};
"""
    yield COLOR_FILTER, """std::unique_ptr<DarkModeColorFilter> DarkModeColorFilter::Create() {
  return std::make_unique<LABColorFilter>();
}
""", """std::unique_ptr<DarkModeColorFilter> DarkModeColorFilter::Create(bool lighten) {
  return std::make_unique<LABColorFilter>(lighten);
}
"""

    # The filter: its direction from the settings, and the one lightening filter.
    yield FILTER_H, "}  // namespace blink\n\n#endif  // THIRD_PARTY_BLINK_RENDERER_PLATFORM_GRAPHICS_DARK_MODE_FILTER_H_\n", \
        """// Arx (DEV-1562, page_tones_overlay.py): the filter of forced lightening, one
// for the main thread, where pages paint.
PLATFORM_EXPORT DarkModeFilter& ArxLightModeFilter();

}  // namespace blink

#endif  // THIRD_PARTY_BLINK_RENDERER_PLATFORM_GRAPHICS_DARK_MODE_FILTER_H_
"""
    yield FILTER, '#include "third_party/blink/renderer/platform/graphics/dark_mode_settings.h"\n', \
        '#include "third_party/blink/renderer/platform/graphics/dark_mode_settings.h"\n' + BUILDER_INCLUDE
    yield FILTER, "constexpr SkColor SK_ColorDark = SkColorSetARGB(0xFF, 0x12, 0x12, 0x12);\n", \
        "// Arx (DEV-1562): the darkened ground, as dark_mode_color_filter.cc draws it.\n" \
        f"constexpr SkColor SK_ColorDark = SkColorSetARGB(0xFF, 0x{DARK_GROUND:02X}, 0x{DARK_GROUND:02X}, 0x{DARK_GROUND:02X});\n"
    yield FILTER, "  color_filter = DarkModeColorFilter::Create();\n", \
        "  color_filter = DarkModeColorFilter::Create(settings.lighten);\n"
    yield FILTER, """size_t DarkModeFilter::GetInvertedColorCacheSizeForTesting() {
  return inverted_color_cache_->size();
}
""", """size_t DarkModeFilter::GetInvertedColorCacheSizeForTesting() {
  return inverted_color_cache_->size();
}

// Arx (DEV-1562). Never destroyed.
DarkModeFilter& ArxLightModeFilter() {
  static DarkModeFilter* filter = new DarkModeFilter(ArxLightModeSettings());
  return *filter;
}
"""

    # Where filters are made.
    yield GRAPHICS_CONTEXT, """DarkModeFilter* GraphicsContext::GetDarkModeFilter() {
  if (!dark_mode_filter_) {
""", "DarkModeFilter* GraphicsContext::GetDarkModeFilter() {\n" + LIGHTENED % "&" + "  if (!dark_mode_filter_) {\n"
    yield GRADIENT, BUILDER_INCLUDE, BUILDER_INCLUDE + FILTER_INCLUDE
    yield GRADIENT, """DarkModeFilter& Gradient::EnsureDarkModeFilter() {
  if (!dark_mode_filter_) {
""", "DarkModeFilter& Gradient::EnsureDarkModeFilter() {\n" + LIGHTENED % "" + "  if (!dark_mode_filter_) {\n"
    yield FRAME_VIEW, BUILDER_INCLUDE, BUILDER_INCLUDE + FILTER_INCLUDE
    yield FRAME_VIEW, """    doc_bg = Color::FromSkColor4f(EnsureDarkModeFilter().InvertColorIfNeeded(
        doc_bg.toSkColor4f(), DarkModeFilter::ElementRole::kBackground));
""", """    // Arx (DEV-1562): forced without a dark scheme is forced lightening.
    DarkModeFilter& arx_filter = background_source->Style().DarkColorScheme()
                                     ? EnsureDarkModeFilter()
                                     : ArxLightModeFilter();
    doc_bg = Color::FromSkColor4f(arx_filter.InvertColorIfNeeded(
        doc_bg.toSkColor4f(), DarkModeFilter::ElementRole::kBackground));
"""
    yield FRAME_VIEW, """  std::optional<MobileFriendlinessChecker::PaintScope> mf_scope;
  if (mobile_friendliness_checker_)
    mf_scope.emplace(*mobile_friendliness_checker_);
""", """  // Arx (DEV-1562): a lightened page paints through the lightening filter.
  ArxLightenPaintScope arx_lighten_scope(
      GetFrame().GetDocument() &&
      GetFrame().GetDocument()->GetStyleEngine().ArxForceLightEnabled());

  std::optional<MobileFriendlinessChecker::PaintScope> mf_scope;
  if (mobile_friendliness_checker_)
    mf_scope.emplace(*mobile_friendliness_checker_);
"""

    # Styles: a light scheme marked forced.
    yield COMPUTED_STYLE_H, "  bool ForceDark() const { return DarkColorScheme() && ColorSchemeForced(); }\n", \
        """  // Arx (DEV-1562): a forced scheme without dark is forced lightening, which
  // paints through the same calls. Upstream never forces a light scheme.
  bool ForceDark() const { return ColorSchemeForced(); }
"""
    yield COMPUTED_STYLE_H, """      mojom::blink::PreferredColorScheme preferred_color_scheme,
      bool force_dark);
""", """      mojom::blink::PreferredColorScheme preferred_color_scheme,
      bool force_dark,
      bool arx_force_light = false);
"""
    yield COMPUTED_STYLE, """    mojom::blink::PreferredColorScheme preferred_color_scheme,
    bool force_dark) {
""", """    mojom::blink::PreferredColorScheme preferred_color_scheme,
    bool force_dark,
    bool arx_force_light) {
"""
    yield COMPUTED_STYLE, "  bool has_only = flags & static_cast<ColorSchemeFlags>(ColorSchemeFlag::kOnly);\n", \
        """  bool has_only = flags & static_cast<ColorSchemeFlags>(ColorSchemeFlag::kOnly);
  // Arx (DEV-1562): forced lightening, the mirror of forced darkening: a light
  // scheme, marked forced so painting runs it through the lightening filter.
  // 'only' opts an element out, as it does there.
  if (arx_force_light && !has_only) {
    SetDarkColorScheme(false);
    SetColorSchemeForced(true);
    SetColorSchemeFlagsIsNormal(
        flags == static_cast<ColorSchemeFlags>(ColorSchemeFlag::kNormal));
    return;
  }
"""
    yield STYLE_RESOLVER, "                             engine.GetForceDarkModeEnabled());\n", \
        "                             engine.GetForceDarkModeEnabled(),\n" \
        "                             engine.ArxForceLightEnabled());\n"
    yield LONGHANDS, "      document.GetStyleEngine().GetForceDarkModeEnabled());\n", \
        "      document.GetStyleEngine().GetForceDarkModeEnabled(),\n" \
        "      document.GetStyleEngine().ArxForceLightEnabled());\n"

    # The style engine: the pair of preferences, read as lightening.
    yield STYLE_ENGINE_H, "  bool GetForceDarkModeEnabled() const { return force_dark_mode_enabled_; }\n", \
        """  bool GetForceDarkModeEnabled() const { return force_dark_mode_enabled_; }
  // Arx (DEV-1562): the page is lightened (page_tones_overlay.py).
  bool ArxForceLightEnabled() const { return arx_force_light_enabled_; }
"""
    # Before the line dark_pages_overlay inserts after.
    yield STYLE_ENGINE_H, "  bool force_dark_mode_enabled_{false};\n", \
        "  bool arx_force_light_enabled_{false};\n  bool force_dark_mode_enabled_{false};\n"
    yield STYLE_ENGINE, "  bool media_feature_override_color_scheme = false;\n", \
        """  // Arx (DEV-1562): forced darkening asked for with a light preferred scheme
  // is forced lightening (dark_pages_bridge.mm, PageTone::kLighten). Read from
  // the page's settings, which its frames in other processes share.
  bool old_arx_force_light_enabled = arx_force_light_enabled_;
  arx_force_light_enabled_ =
      settings->GetForceDarkModeEnabled() &&
      settings->GetPreferredColorScheme() ==
          mojom::blink::PreferredColorScheme::kLight;
  if (arx_force_light_enabled_) {
    force_dark_mode_enabled_ = false;
  }
  bool media_feature_override_color_scheme = false;
"""
    yield STYLE_ENGINE, """    preferred_contrast_ = mojom::blink::PreferredContrast::kNoPreference;
    force_dark_mode_enabled_ = false;
""", """    preferred_contrast_ = mojom::blink::PreferredContrast::kNoPreference;
    force_dark_mode_enabled_ = false;
    arx_force_light_enabled_ = false;
"""
    yield STYLE_ENGINE, "      force_dark_mode_enabled_ != old_force_dark_mode_enabled) {\n", \
        "      force_dark_mode_enabled_ != old_force_dark_mode_enabled ||\n" \
        "      arx_force_light_enabled_ != old_arx_force_light_enabled) {\n"

    yield from lightening_faults()
    yield from declared_dark()
    yield from drawn_light()


def lightening_faults():
    """What the first build of forced lightening got wrong (the module's list).

    Added after that build, so each anchor is an upstream line outside the
    text the patches above insert: a tree that has them takes these on top.
    """
    # Images: picked for the filter's direction.
    yield IMAGE_CLASSIFIER_H, "  DarkModeImageClassifier();\n  ~DarkModeImageClassifier();\n", \
        """  // Arx (DEV-1562, page_tones_overlay.py): `arx_lighten` picks images for
  // forced lightening.
  explicit DarkModeImageClassifier(bool arx_lighten = false);
  ~DarkModeImageClassifier();
"""
    yield IMAGE_CLASSIFIER_H, "  FRIEND_TEST_ALL_PREFIXES(DarkModeImageClassifierTest, BlockSamples);\n", \
        "  const bool arx_lighten_;\n\n  FRIEND_TEST_ALL_PREFIXES(DarkModeImageClassifierTest, BlockSamples);\n"
    yield IMAGE_CLASSIFIER, "DarkModeImageClassifier::DarkModeImageClassifier() = default;\n", \
        "DarkModeImageClassifier::DarkModeImageClassifier(bool arx_lighten)\n    : arx_lighten_(arx_lighten) {}\n"
    yield IMAGE_CLASSIFIER, """  if (features.transparency_ratio > kFeatureTransparencyRatioThreshold &&
      features.high_luminance_ratio > kFeatureHighLuminanceThreshold) {
""", """  // Arx (DEV-1562): lightening reads this the other way round. Only such an
  // image would be lost on a light ground, so it alone goes on down the tree,
  // which still keeps the colorful and the photographic as they are.
  const bool arx_light_on_transparent =
      features.transparency_ratio > kFeatureTransparencyRatioThreshold &&
      features.high_luminance_ratio > kFeatureHighLuminanceThreshold;
  if (arx_light_on_transparent != arx_lighten_) {
"""
    yield IMAGE_CACHE_H, '#include "third_party/blink/renderer/platform/geometry/geometry_hash_traits.h"\n', \
        '#include <memory>\n\n#include "third_party/blink/renderer/platform/geometry/geometry_hash_traits.h"\n'
    yield IMAGE_CACHE_H, """  void Clear() { cache_.clear(); }

 private:
  HashMap<SkIRect, sk_sp<cc::ColorFilter>> cache_;
""", """  void Clear() {
    cache_.clear();
    arx_lightened_.reset();
  }

  // Arx (DEV-1562, page_tones_overlay.py): what forced lightening decided for
  // the image, apart from what forced darkening did. A page of each can draw
  // one image.
  DarkModeImageCache* ArxLightened() {
    if (!arx_lightened_) {
      arx_lightened_ = std::make_unique<DarkModeImageCache>();
    }
    return arx_lightened_.get();
  }

 private:
  HashMap<SkIRect, sk_sp<cc::ColorFilter>> cache_;
  std::unique_ptr<DarkModeImageCache> arx_lightened_;
"""
    yield FILTER, "  DarkModeImageCache* cache = image->GetDarkModeImageCache();\n", \
        """  DarkModeImageCache* cache = image->GetDarkModeImageCache();
  // Arx (DEV-1562): each direction keeps its own answer for the image.
  if (filter->ArxLightens()) {
    cache = cache->ArxLightened();
  }
"""
    yield FILTER, "  image_classifier = std::make_unique<DarkModeImageClassifier>();\n", \
        """  // Arx (DEV-1562): images are picked for the filter's direction.
  arx_lighten = settings.lighten;
  image_classifier =
      std::make_unique<DarkModeImageClassifier>(settings.lighten);
"""
    yield FILTER_H, "  size_t GetInvertedColorCacheSizeForTesting();\n", \
        """  size_t GetInvertedColorCacheSizeForTesting();

  // Arx (DEV-1562, page_tones_overlay.py): this is the filter of forced
  // lightening.
  bool ArxLightens() const { return immutable_.arx_lighten; }
"""
    yield FILTER_H, "    sk_sp<cc::ColorFilter> image_filter;\n  };\n", \
        "    sk_sp<cc::ColorFilter> image_filter;\n    // Arx (DEV-1562).\n    bool arx_lighten = false;\n  };\n"

    # Borders, and text on a surface that stays: by the element's own background.
    yield FILTER_H, "  bool ShouldApplyToColor(const SkColor4f& color, ElementRole role);\n", \
        """  bool ShouldApplyToColor(const SkColor4f& color, ElementRole role);

  // Arx (DEV-1562, page_tones_overlay.py): what forced lightening does with a
  // color that is drawn on `surface`, the background of the element's own.
  // Nothing when this filter darkens, or when the role's own rule applies.
  std::optional<SkColor4f> ArxLightenOnSurface(const SkColor4f& color,
                                               ElementRole role,
                                               const SkColor4f& surface);
"""
    yield FILTER, """bool DarkModeFilter::ShouldApplyToColor(const SkColor4f& color,
                                        ElementRole role) {
""", """// Arx (DEV-1562). Upstream's rule for a border, a foreground toned down
// against a dark ground, is for darkening. Here the surface decides. Where it
// turns light the border's lightness is mirrored: a faint edge stays faint,
// and a white outline turns dark with its text. Where it stays, the border is
// the page's own and stays, and so does text on it: the label of a colored
// button. An element without a background says nothing about the surface, so
// its border is mirrored only when it is dark, and its text goes by the rule
// for foregrounds.
std::optional<SkColor4f> DarkModeFilter::ArxLightenOnSurface(
    const SkColor4f& color,
    ElementRole role,
    const SkColor4f& surface) {
  if (!immutable_.arx_lighten || !immutable_.color_filter) {
    return std::nullopt;
  }
  const bool known = surface.fA >= 0.5f;
  const bool stays =
      known && !ShouldApplyToColor(surface, ElementRole::kBackground);
  switch (role) {
    case ElementRole::kBorder: {
      const bool mirrored =
          known ? !stays : ShouldApplyToColor(color, ElementRole::kBackground);
      return mirrored ? inverted_color_cache_->GetInvertedColor(
                            immutable_.color_filter.get(), color)
                      : color;
    }
    case ElementRole::kForeground:
      return stays ? std::make_optional(color) : std::nullopt;
    default:
      return std::nullopt;
  }
}

bool DarkModeFilter::ShouldApplyToColor(const SkColor4f& color,
                                        ElementRole role) {
"""
    yield FILTER, """  switch (role) {
    case ElementRole::kBorder:
    case ElementRole::kSVG:
""", """  // Arx (DEV-1562): asked without a surface, a lightened border is mirrored
  // only when it is dark (ArxLightenOnSurface).
  if (immutable_.arx_lighten && role == ElementRole::kBorder) {
    role = ElementRole::kBackground;
  }
  switch (role) {
    case ElementRole::kBorder:
    case ElementRole::kSVG:
"""
    yield FILTER, """  return AdjustDarkenColor(
      InvertColorIfNeeded(color, role), role,
""", """  // Arx (DEV-1562): a lightened border, and text on a surface that stays.
  if (std::optional<SkColor4f> arx_color =
          ArxLightenOnSurface(color, role, contrast_background)) {
    return *arx_color;
  }
  return AdjustDarkenColor(
      InvertColorIfNeeded(color, role), role,
"""
    yield FILTER, """  cc::PaintFlags dark_mode_flags = flags;
  SkColor4f flags_color = flags.getColor4f();
""", """  cc::PaintFlags dark_mode_flags = flags;
  SkColor4f flags_color = flags.getColor4f();
  // Arx (DEV-1562): a lightened border, and text on a surface that stays.
  if (std::optional<SkColor4f> arx_color =
          ArxLightenOnSurface(flags_color, role, contrast_background)) {
    dark_mode_flags.setColor(*arx_color);
    return std::make_optional<cc::PaintFlags>(std::move(dark_mode_flags));
  }
"""

    # Box shadows stay.
    yield BOX_PAINTER, '#include "third_party/blink/renderer/platform/graphics/blend_mode.h"\n', \
        '#include "third_party/blink/renderer/platform/graphics/blend_mode.h"\n' + BUILDER_INCLUDE
    yield BOX_PAINTER, """  return style.ForceDark()
             ? Color::FromSkColor4f(
                   context.GetDarkModeFilter()->InvertColorIfNeeded(
""", """  // Arx (DEV-1562): a lightened page keeps its shadows. They are dark on a
  // dark page too, and the rule for backgrounds would turn them white.
  if (ArxLightensPaint()) {
    return resolved_shadow_color;
  }
  return style.ForceDark()
             ? Color::FromSkColor4f(
                   context.GetDarkModeFilter()->InvertColorIfNeeded(
"""


def declared_dark():
    """A darkened page is darkened though its color-scheme includes dark.

    Added after the builds that have the patches above: the anchor is an
    upstream line outside the text they insert.
    """
    yield COMPUTED_STYLE, "  SetColorSchemeForced(forced_scheme);\n", \
        """  // Arx (DEV-1562): a page Arx darkens is darkened though its color-scheme
  // includes dark. Upstream takes that word for a dark theme and leaves the
  // element alone, but a page can declare `light dark` and style itself light
  // only (Gmail). The used scheme stays dark, and the filter leaves dark
  // surfaces and light text as they are, so a real dark theme is drawn nearly
  // as it was. 'only' still opts an element out, and forced lightening
  // returned above.
  if (force_dark && !has_only) {
    forced_scheme = true;
  }
  SetColorSchemeForced(forced_scheme);
"""


def drawn_light():
    """A page measured light is darkened over the dark rules it has.

    Added after the builds that have the patches above: each anchor is an
    upstream line outside the text they insert.
    """
    yield STYLE_ENGINE, """  const PreferenceOverrides* preference_overrides =
      GetDocument().GetPage()->GetPreferenceOverrides();
""", """  // Arx (DEV-1562): the app measured this page light while its dark theme was
  // asked for, so the dark rules that apply in it are no dark theme and the
  // forcing stays over them (DEV-1077 dropped it above). The bridge says so
  // with a light root scrollbar scheme beside forced darkening and a dark
  // preferred scheme (dark_pages_bridge.mm, PageTone::kDarkenDrawnLight). Read
  // from the page's settings, so its frames in other processes follow.
  if (settings->GetForceDarkModeEnabled() &&
      settings->GetPreferredColorScheme() ==
          mojom::blink::PreferredColorScheme::kDark &&
      settings->GetPreferredRootScrollbarColorScheme() ==
          mojom::blink::PreferredColorScheme::kLight) {
    force_dark_mode_enabled_ = true;
  }
  const PreferenceOverrides* preference_overrides =
      GetDocument().GetPage()->GetPreferenceOverrides();
"""
    # The root scrollbar scheme is part of that signal, so a change to it alone
    # (kDarken to kDarkenDrawnLight and back) has to reach UpdateColorScheme.
    yield BLINK_SETTINGS, """      name: "preferredRootScrollbarColorScheme",
      initial: "mojom::blink::PreferredColorScheme::kLight",
      invalidate: ["Paint"],
""", """      name: "preferredRootScrollbarColorScheme",
      initial: "mojom::blink::PreferredColorScheme::kLight",
      // Arx (DEV-1562): beside forced darkening it also says whether a
      // document's own dark rules turn the forcing off (style_engine.cc).
      invalidate: ["ColorScheme", "Paint"],
"""


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
