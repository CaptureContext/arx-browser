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

Images go through the same classifier as in forced darkening, which picks
icon-like images by their colors, not by their direction: a white icon on a
lightened page is inverted to dark.

A gentler darkening, measured against Safari 27.3's Adaptive Dark Mode on
`Scripts/site_appearance` (`.agents/research/site-appearance.md`):

- A foreground is inverted only under brightness 128, down from 150. The LAB
  inversion maps lightness L to about 110 - L, so a foreground above L 55 came
  out darker, which never helps on a dark ground: muted text on a page that is
  already dark, syntax colors in a dark code block.
- White becomes `#1f1f1f`, not `#121212`, and inverted text stops at L 90, so
  black text becomes about `#e2e2e2`, not white.

The four numbers are named constants here, to tune after looking at a build.

Applies after `dark_pages_overlay`. Every anchor is an upstream line, and where
that overlay inserts after a line this one inserts before it, so each still
applies once on a tree that has the other.
"""
from .overlay import replace_once

GRAPHICS = "third_party/blink/renderer/platform/graphics/"
SETTINGS_H = GRAPHICS + "dark_mode_settings.h"
BUILDER_H = GRAPHICS + "dark_mode_settings_builder.h"
BUILDER = GRAPHICS + "dark_mode_settings_builder.cc"
CLASSIFIER = GRAPHICS + "dark_mode_color_classifier.cc"
COLOR_FILTER_H = GRAPHICS + "dark_mode_color_filter.h"
COLOR_FILTER = GRAPHICS + "dark_mode_color_filter.cc"
FILTER_H = GRAPHICS + "dark_mode_filter.h"
FILTER = GRAPHICS + "dark_mode_filter.cc"
GRAPHICS_CONTEXT = GRAPHICS + "graphics_context.cc"
GRADIENT = GRAPHICS + "gradient.cc"
FRAME_VIEW = "third_party/blink/renderer/core/frame/local_frame_view.cc"
COMPUTED_STYLE_H = "third_party/blink/renderer/core/style/computed_style.h"
COMPUTED_STYLE = "third_party/blink/renderer/core/style/computed_style.cc"
STYLE_ENGINE_H = "third_party/blink/renderer/core/css/style_engine.h"
STYLE_ENGINE = "third_party/blink/renderer/core/css/style_engine.cc"
STYLE_RESOLVER = "third_party/blink/renderer/core/css/resolver/style_resolver.cc"
LONGHANDS = "third_party/blink/renderer/core/css/properties/longhands/longhands_custom.cc"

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


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
