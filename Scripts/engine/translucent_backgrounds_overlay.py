"""Translucent backgrounds (DEV-1505, 13 Dec 2026): Arx's pages paint their background colors
fainter, by a factor of their own alpha, so the window shows through them.

Max: "reduce the current one so that if user uses semi-transparent colors, they will be adjusted
accordingly rather than just have their opacity changed to absolute values". Each element's
background color keeps its hue and has its alpha multiplied:

- the root element and body by 0.05,
- headers by 0.40: `<header>`, `<nav>`, `role="banner"` or `role="navigation"`, and any fixed or
  sticky box, which the page scrolls under,
- everything else, pseudo-elements included, by 0.25.

Stacked backgrounds still blend, only more faintly. Images, gradients, video, canvases, text,
borders and shadows are untouched.

The adjustment runs in `StyleAdjuster::RunUncacheableStyleAdjustment`, which Blink runs on every
style resolution after the matched-properties cache, so the factor is never cached with a style
another element reuses, and never applied twice. Because it changes the computed style, every
later change follows by itself: content a script adds, `:hover` and other states, class changes,
transitions and animations (which run between already scaled values). Blink's own decisions
that read the color, such as whether a background is opaque enough to hide what's under it, see
the faint one, so nothing culls what now shows through. `getComputedStyle` reports the faint
color too.

Only http(s) and file documents, never while printing or in forced colors mode, so Chrome's own
pages, DevTools, extension pages and the PDF viewer are untouched. A color that depends on
`currentcolor` or an unresolved color function, and system colors, are left as they are.

`blink::features::kArxTranslucentBackgrounds` is off by default; the engine turns it on with
`--enable-features` when `ARX_TRANSPARENT_PAGES` is `on` (`engine_bridge.mm`), and Chromium copies
feature state to renderers. The app also gives each page a transparent base color
(`ArxEngineSetPageTransparentBackground`), so the faint root shows the page card behind it.

Blink is shared code without a Mac guard here; Arx builds only for the Mac. If an anchor changes,
the build stops.
"""
from .overlay import replace_once

FEATURES_HEADER = "third_party/blink/public/common/features.h"
FEATURES_SOURCE = "third_party/blink/common/features.cc"
STYLE_ADJUSTER = "third_party/blink/renderer/core/css/resolver/style_adjuster.cc"

ROOT_FACTOR = 0.05
HEADER_FACTOR = 0.40
OTHER_FACTOR = 0.25

ADJUSTMENT = f'''namespace {{

// Arx (DEV-1505): how much of its background color an element keeps.
float ArxTranslucentBackgroundFactor(const ComputedStyleBuilder& builder,
                                     const Element& element,
                                     const Element* element_or_pseudo_element) {{
  if (element_or_pseudo_element && element_or_pseudo_element != &element) {{
    return {OTHER_FACTOR}f;
  }}
  const Document& document = element.GetDocument();
  if (&element == document.documentElement() || &element == document.body()) {{
    return {ROOT_FACTOR}f;
  }}
  if (builder.GetPosition() == EPosition::kFixed ||
      builder.GetPosition() == EPosition::kSticky ||
      element.HasTagName(html_names::kHeaderTag) ||
      element.HasTagName(html_names::kNavTag)) {{
    return {HEADER_FACTOR}f;
  }}
  const AtomicString& role = element.FastGetAttribute(html_names::kRoleAttr);
  if (role == "banner" || role == "navigation") {{
    return {HEADER_FACTOR}f;
  }}
  return {OTHER_FACTOR}f;
}}

// Arx (DEV-1505): `color` with its alpha multiplied by `factor`, or nothing
// for a color to leave alone.
std::optional<StyleColor> ArxTranslucentBackgroundColor(const StyleColor& color,
                                                        float factor) {{
  if (!color.IsAbsoluteColor() || color.IsSystemColorIncludingDeprecated()) {{
    return std::nullopt;
  }}
  Color scaled = color.GetColor();
  if (scaled.IsFullyTransparent()) {{
    return std::nullopt;
  }}
  scaled.SetAlpha(scaled.Alpha() * factor);
  return StyleColor(scaled);
}}

// Arx (DEV-1505): the factor for an element's background, or 1 while
// kArxTranslucentBackgrounds is off and outside http(s) and file documents.
float ArxTranslucentBackgroundFactorFor(const ComputedStyleBuilder& builder,
                                        const Element& element,
                                        const Element* element_or_pseudo_element) {{
  static const bool enabled =
      base::FeatureList::IsEnabled(features::kArxTranslucentBackgrounds);
  if (!enabled) {{
    return 1;
  }}
  const Document& document = element.GetDocument();
  const KURL& url = document.Url();
  if (document.Printing() || document.InForcedColorsMode() ||
      !(url.ProtocolIsInHttpFamily() || url.IsLocalFile())) {{
    return 1;
  }}
  return ArxTranslucentBackgroundFactor(builder, element,
                                        element_or_pseudo_element);
}}

}}  // namespace

'''

UNCACHEABLE = "void StyleAdjuster::RunUncacheableStyleAdjustment(\n"

# Here, not in the helpers: the builder's color getters are protected, and StyleAdjuster is its
# friend.
CALL = """  // Arx (DEV-1505): translucent backgrounds.
  if (const float factor = ArxTranslucentBackgroundFactorFor(
          builder, element, element_or_pseudo_element);
      factor < 1) {
    if (std::optional<StyleColor> color =
            ArxTranslucentBackgroundColor(builder.BackgroundColor(), factor)) {
      builder.SetBackgroundColor(*color);
    }
    if (std::optional<StyleColor> color = ArxTranslucentBackgroundColor(
            builder.InternalVisitedBackgroundColor(), factor)) {
      builder.SetInternalVisitedBackgroundColor(*color);
    }
  }

"""
BODY = (
    "    const ComputedStyle* parent_style) {\n"
    "  // Elements are almost never view transition scopes (i.e., we get an\n"
)


def patches():
    yield FEATURES_HEADER, "BLINK_COMMON_EXPORT BASE_DECLARE_FEATURE(kAdHighlightLabel);\n", (
        "BLINK_COMMON_EXPORT BASE_DECLARE_FEATURE(kAdHighlightLabel);\n"
        "// Arx (DEV-1505): pages paint their background colors fainter.\n"
        "BLINK_COMMON_EXPORT BASE_DECLARE_FEATURE(kArxTranslucentBackgrounds);\n")
    yield FEATURES_SOURCE, "BASE_FEATURE(kAdHighlightLabel, base::FEATURE_DISABLED_BY_DEFAULT);\n", (
        "BASE_FEATURE(kAdHighlightLabel, base::FEATURE_DISABLED_BY_DEFAULT);\n\n"
        "// Arx (DEV-1505): pages paint their background colors fainter; the engine\n"
        "// turns it on for ARX_TRANSPARENT_PAGES.\n"
        "BASE_FEATURE(kArxTranslucentBackgrounds, base::FEATURE_DISABLED_BY_DEFAULT);\n")
    yield STYLE_ADJUSTER, UNCACHEABLE, ADJUSTMENT + UNCACHEABLE
    yield STYLE_ADJUSTER, BODY, (
        "    const ComputedStyle* parent_style) {\n" + CALL +
        "  // Elements are almost never view transition scopes (i.e., we get an\n")


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
