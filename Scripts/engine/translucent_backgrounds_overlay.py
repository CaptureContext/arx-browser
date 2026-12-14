"""Translucent backgrounds (DEV-1505): Arx's pages paint their background colors fainter, by a
factor of their own alpha, so the window shows through them.

Max, 13 Dec 2026: "reduce the current one so that if user uses semi-transparent colors, they will
be adjusted accordingly rather than just have their opacity changed to absolute values". Each
element's background color keeps its hue and has its alpha multiplied:

- the root element and body by 0.05,
- headers by 0.40: `<header>`, `<nav>`, `role="banner"` or `role="navigation"`, and any sticky box
  or fixed bar, which the page scrolls under,
- everything else, pseudo-elements included, by 0.25.

Max, 14 Dec 2026, after trying it: "buttons, different controls and sheets also become
semi-transparent … we shouldn't reduce it's opacity". Controls and overlays keep their own colors
(factor 1), with everything inside them:

- controls: `<button>`, `<input>`, `<select>`, `<textarea>`, `<option>`, `<optgroup>`,
  `<progress>`, `<meter>`, and the roles button, switch, checkbox, radio, tab, slider, option,
  menuitem, menuitemcheckbox, menuitemradio, combobox, textbox, searchbox and spinbutton;
- a link, `<summary>` or `<label>` styled as a button: laid out inline (inline-block, inline-flex
  and the like, before a flex or grid parent blockifies it), with a rounded corner and side
  padding (a background too, or there's nothing to scale);
- overlays: anything in the top layer (a modal `<dialog>`, an open popover, a fullscreen element),
  any `<dialog>`, any `popover` element, GitHub's `<details-menu>`, the roles dialog, alertdialog,
  menu, listbox and tooltip, and `aria-modal="true"`;
- floating boxes: an absolutely or fixed positioned box with a z-index of 10 or more, except a
  header (above) and a fixed bar that spans the viewport one way only (left and right both set, or
  a 100% width, without the same top to bottom), which keeps 0.40. A fixed box set on all four
  sides, a modal's backdrop or shell, floats.

Stacked backgrounds still blend, only more faintly. Images, gradients, video, canvases, text,
borders and shadows are untouched.

The adjustment runs in `StyleAdjuster::RunUncacheableStyleAdjustment`, which Blink runs on every
style resolution after the matched-properties cache, so the factor is never cached with a style
another element reuses, and never applied twice. Because it changes the computed style, every
later change follows by itself: content a script adds, `:hover` and other states, class changes,
transitions and animations (which run between already scaled values). Blink's own decisions that
read the color, such as whether a background is opaque enough to hide what's under it, see the
faint one, so nothing culls what now shows through. `getComputedStyle` reports the faint color too.

Whether an element sits in a control or an overlay is a walk up the flat tree to the body, reading
each ancestor's markup and its already resolved style. An element whose ancestor becomes an overlay
later, without the subtree being styled again, keeps the factor it had until it is; overlays are
almost always shown by rendering their subtree anew (display, a portal, a popover or a dialog
opening), which styles it.

Only the outermost main frame's document scales (Max, 14 Dec 2026: "iFrames should probably be
ignored by default"): a document in an iframe, same-origin or not, a fenced frame or a portal
keeps its own backgrounds, and so does the `<iframe>`, `<frame>`, `<embed>`, `<object>` or
`<fencedframe>` box itself in the page around it, so an embedded page reads as its site drew it.

Only http(s) and file documents, never while printing or in forced colors mode, so Chrome's own
pages, DevTools, extension pages and the PDF viewer are untouched. A color that depends on
`currentcolor` or an unresolved color function, and system colors, are left as they are.

`blink::features::kArxTranslucentBackgrounds` is off by default; the engine turns it on with
`--enable-features` when `ARX_TRANSPARENT_PAGES` is `on` (`engine_bridge.mm`), and Chromium copies
feature state to renderers. The app also gives each page a transparent base color
(`ArxEngineSetPageTransparentBackground`), so the faint root shows the page card behind it.

The helpers live in a whole file, `arx_translucent_backgrounds.h`, rewritten on every application,
so changing them never applies twice; `style_adjuster.cc` gets only its include and the call. A
tree patched by the first version (13 Dec), which inserted the helpers into `style_adjuster.cc`,
has that block taken out first (`ROUND_1_ADJUSTMENT`).

Sites can take part (DEV-1556, Max, 14 Dec 2026: a site can detect the mode, declare its own
opacity, and stop Arx fading automatically; Boosts set the same properties):

- `@media (-arx-transparent-page)` matches in a document Arx shows transparent: the feature on,
  the outermost main frame, an http(s) or file document, not printing, no forced colors. A real
  media feature, so it needs Blink's parser (`media_feature_names.json5`, the parser's list of
  features allowed without a value, and an evaluator); it takes no value.
- `--arx-transparent-mode: auto | manual`, usually on `:root`, inherited. `manual` means the site
  draws its own translucency: Arx fades nothing by its own rules.
- `--arx-transparent-factor: <number> | <percentage> | none` on any element, inherited: the
  factor for the element's background alpha, clamped to 0…1; `none` is 1, the site's own color.
  Set on an element itself, it wins over every rule, controls and overlays included. Inherited
  from an ancestor, it replaces the automatic factors, but controls, overlays, embedded pages and
  links styled as buttons inside still keep their own colors.

Max, 14 Dec 2026, round 3, after Railway's sheets mixed with the canvas under them: "if we use
transparent, it's a good idea to add blurs so that the elements behind can be blurred … the
feature itself is disabled by default". A site's page look and the blur reach Blink as the same
properties, from the app's Boost sheet (`BoostStyles`):

- `--arx-transparent-mode: off` keeps a document opaque: no factor applies to anything in it, the
  declared ones included. The app sets it on `:root` for a site whose page look is Dark or Light,
  and gives that page its base color back. `@media (-arx-transparent-page)` still matches, since
  a media query can't read the style it decides.
- `--arx-transparent-blur: <length> | <number> | none`, inherited, in CSS pixels up to
  {MAXIMUM_BLUR}: the app sets it on `:root` while Settings › Appearance › Blur Behind Page
  Elements is on (off by default: every blurred box is one more offscreen pass for the GPU). Then
  an element whose background color Arx made fainter (a factor under 1, the root and body aside)
  and that sits over other content, a sticky, fixed or absolutely positioned box or a header, gets
  `backdrop-filter: blur(<radius>)`. Not one whose ancestor already has a backdrop filter, which
  would sample a blurred layer again for little to see, and not one that sets its own; a site sets
  `none` to have none. In-flow boxes show only the root behind them, which the window's own
  material already blurs, so they get none.

Round 4 (Max, 14 Dec 2026): Railway's service panel and canvas toolbar stayed sharp with the blur
on. Their positioned boxes paint nothing, and an in-flow child inside paints the background: the
rounded boxes of the toolbar, the panel's body. So the first box that paints inside a box over
other content gets the blur too: up to {PAINTER_DEPTH} ancestors that paint nothing, the nearest
of them sitting over, and not one that covers the whole page both ways (an app's full-window
wrapper), so the cards of a page under such a wrapper stay unblurred. A relatively positioned box
with a z-index of its own sits over too: a layout can raise a panel over a canvas without taking it
out of the flow.

Round 5 (Max's computed chain from Railway's side panel, 14 Dec 2026): the painter is a static
grid row whose parent, the pane, is a static grid item raised with `z-index: 30`, inside a
relative wrapper with `inset-0` over the canvas. A grid or flex item honours a z-index without
being positioned, so such an item with a z-index of its own sits over other content too.

Round 7 (Max, 15 Dec 2026): "on github some things like circles marking used language are made
transparent". Small solid shapes are content, not surfaces, so they keep their own colors: a box
with both sides fixed at most 32 CSS pixels (GitHub's 12-pixel language dots, badges,
avatar placeholders), and a thin strip, its own fixed height or its parent's at most
12 (GitHub's 8-pixel language bar and its segments, progress bars, rules). A height of
0 doesn't count: a box sized by its padding is a surface.

Custom properties, not prefixed ones: Blink reads them in the style adjustment and WebKit's
script reads them with `getComputedStyle`, with no parser work, so one Boost stylesheet works on
both engines; the media feature is how a site detects support, since `@supports` accepts any
custom property.

Blink is shared code without a Mac guard here; Arx builds only for the Mac. If an anchor changes,
the build stops.
"""
from .overlay import replace_once

FEATURES_HEADER = "third_party/blink/public/common/features.h"
FEATURES_SOURCE = "third_party/blink/common/features.cc"
STYLE_ADJUSTER = "third_party/blink/renderer/core/css/resolver/style_adjuster.cc"
HELPERS = "third_party/blink/renderer/core/css/resolver/arx_translucent_backgrounds.h"
PAGE = "third_party/blink/renderer/core/css/arx_transparent_page.h"
CSS_BUILD = "third_party/blink/renderer/core/css/build.gni"
MEDIA_FEATURE_NAMES = "third_party/blink/renderer/core/css/media_feature_names.json5"
MEDIA_QUERY_PARSER = "third_party/blink/renderer/core/css/parser/media_query_parser.cc"
MEDIA_QUERY_EVALUATOR = "third_party/blink/renderer/core/css/media_query_evaluator.cc"

MEDIA_FEATURE = "-arx-transparent-page"
MODE_PROPERTY = "--arx-transparent-mode"
FACTOR_PROPERTY = "--arx-transparent-factor"
BLUR_PROPERTY = "--arx-transparent-blur"
# The largest blur radius, in CSS pixels; BoostStyles.maximumBlur matches it.
MAXIMUM_BLUR = 64

ROOT_FACTOR = 0.05
HEADER_FACTOR = 0.40
OTHER_FACTOR = 0.25
# The z-index from which a positioned box floats over the page as an overlay.
OVERLAY_Z_INDEX = 10
# How many ancestors that paint nothing a blurred box may sit under, below the box over the page.
PAINTER_DEPTH = 3

SWATCH_SIZE = 32
STRIP_HEIGHT = 12

CONTROL_TAGS = ("button", "input", "select", "textarea", "option", "optgroup", "progress", "meter")
EMBED_TAGS = ("iframe", "frame", "embed", "object", "fencedframe")
CONTROL_ROLES = ("button", "switch", "checkbox", "radio", "tab", "slider", "option", "menuitem",
                 "menuitemcheckbox", "menuitemradio", "combobox", "textbox", "searchbox",
                 "spinbutton")
OVERLAY_ROLES = ("dialog", "alertdialog", "menu", "listbox", "tooltip")


_TAG_NAMES = {"iframe": "kIFrameTag"}


def _tags(tags):
    return " ||\n         ".join(
        f"element.HasTagName(html_names::{_TAG_NAMES.get(tag, f'k{tag.capitalize()}Tag')})" for tag in tags)


def _roles(roles):
    return ", ".join(f'"{role}"' for role in roles)


PAGE_SOURCE = f'''// Arx (DEV-1505, DEV-1556): whether a document is shown transparent, and the
// properties a site or a Boost sets. Written by
// Scripts/engine/translucent_backgrounds_overlay.py on every application;
// edit it there.

#ifndef THIRD_PARTY_BLINK_RENDERER_CORE_CSS_ARX_TRANSPARENT_PAGE_H_
#define THIRD_PARTY_BLINK_RENDERER_CORE_CSS_ARX_TRANSPARENT_PAGE_H_

#include <algorithm>
#include <cmath>
#include <optional>

#include "base/feature_list.h"
#include "third_party/blink/public/common/features.h"
#include "third_party/blink/renderer/core/css/css_variable_data.h"
#include "third_party/blink/renderer/core/dom/document.h"
#include "third_party/blink/renderer/core/frame/local_frame.h"
#include "third_party/blink/renderer/platform/weborigin/kurl.h"
#include "third_party/blink/renderer/platform/wtf/text/atomic_string.h"
#include "third_party/blink/renderer/platform/wtf/text/string_to_number.h"
#include "third_party/blink/renderer/platform/wtf/text/wtf_string.h"

namespace blink {{

// Whether Arx shows `document` transparent: kArxTranslucentBackgrounds on, the
// outermost main frame (an iframe, a fenced frame or a portal keeps its own),
// an http(s) or file document, not printing, no forced colors. What
// `@media ({MEDIA_FEATURE})` matches.
inline bool ArxIsTransparentPage(const Document& document) {{
  static const bool enabled =
      base::FeatureList::IsEnabled(features::kArxTranslucentBackgrounds);
  if (!enabled) {{
    return false;
  }}
  const LocalFrame* frame = document.GetFrame();
  if (!frame || !frame->IsOutermostMainFrame()) {{
    return false;
  }}
  const KURL& url = document.Url();
  return !document.Printing() && !document.InForcedColorsMode() &&
         (url.ProtocolIsInHttpFamily() || url.IsLocalFile());
}}

// A custom property's text on a style or a builder, trimmed, or a null string.
template <typename Style>
String ArxTransparentProperty(const Style& style, const char* name) {{
  const AtomicString property(name);
  const CSSVariableData* data = style.GetVariableData(property, true);
  if (!data) {{
    data = style.GetVariableData(property, false);
  }}
  return data ? data->OriginalText().ToString().StripWhiteSpace() : String();
}}

// Whether a site draws its own translucency: {MODE_PROPERTY}: manual.
template <typename Style>
bool ArxTransparentModeIsManual(const Style& style) {{
  return EqualIgnoringAsciiCase(ArxTransparentProperty(style, "{MODE_PROPERTY}"),
                                "manual");
}}

// Whether a document is kept opaque: {MODE_PROPERTY}: off, as the app sets
// it for a site whose page look is Dark or Light.
template <typename Style>
bool ArxTransparentModeIsOff(const Style& style) {{
  return EqualIgnoringAsciiCase(ArxTransparentProperty(style, "{MODE_PROPERTY}"),
                                "off");
}}

// A plain number's value, or nothing.
inline std::optional<float> ArxTransparentNumber(const String& text) {{
  if (text.empty()) {{
    return std::nullopt;
  }}
  const std::optional<float> parsed = text.Is8Bit()
                                          ? CharactersToFloat(text.Span8())
                                          : CharactersToFloat(text.Span16());
  if (!parsed || !std::isfinite(*parsed)) {{
    return std::nullopt;
  }}
  return parsed;
}}

// The blur radius {BLUR_PROPERTY} asks for, in CSS pixels: a length in px or
// a number, clamped to 0…{MAXIMUM_BLUR}; 0 for none or anything else.
template <typename Style>
float ArxTransparentBlurRadius(const Style& style) {{
  String text = ArxTransparentProperty(style, "{BLUR_PROPERTY}");
  if (text.ends_with("px")) {{
    text = text.substr(0, text.length() - 2).StripWhiteSpace();
  }}
  const std::optional<float> radius = ArxTransparentNumber(text);
  return radius ? std::clamp(*radius, 0.0f, {MAXIMUM_BLUR}.0f) : 0;
}}

// A factor's text as a number from 0 to 1: a number, a percentage, or none
// (1); nothing for anything else.
inline std::optional<float> ArxTransparentFactorValue(const String& text) {{
  if (text.empty()) {{
    return std::nullopt;
  }}
  if (EqualIgnoringAsciiCase(text, "none")) {{
    return 1;
  }}
  const bool percentage = text.ends_with('%');
  const String number = percentage ? text.substr(0, text.length() - 1) : text;
  if (number.empty()) {{
    return std::nullopt;
  }}
  const std::optional<float> parsed = number.Is8Bit()
                                          ? CharactersToFloat(number.Span8())
                                          : CharactersToFloat(number.Span16());
  if (!parsed || !std::isfinite(*parsed)) {{
    return std::nullopt;
  }}
  float value = *parsed;
  if (percentage) {{
    value /= 100;
  }}
  return std::clamp(value, 0.0f, 1.0f);
}}

}}  // namespace blink

#endif  // THIRD_PARTY_BLINK_RENDERER_CORE_CSS_ARX_TRANSPARENT_PAGE_H_
'''

EVALUATOR_INCLUDE = '#include "third_party/blink/renderer/core/css/media_query_evaluator.h"\n'
PAGE_INCLUDE = '#include "third_party/blink/renderer/core/css/arx_transparent_page.h"\n'
TRANSFORM_3D_EVAL = "static bool Transform3dMediaFeatureEval(const MediaQueryExpValue& value,\n"
MEDIA_EVAL = f"""// Arx (DEV-1556): ({MEDIA_FEATURE}) matches while Arx shows the document
// transparent. It takes no value.
static bool ArxTransparentPageMediaFeatureEval(const MediaQueryExpValue& value,
                                               MediaQueryOperator,
                                               const MediaValues& media_values) {{
  const Document* document = media_values.GetDocument();
  return !value.IsValid() && document && ArxIsTransparentPage(*document);
}}

"""

HELPERS_SOURCE = f'''// Arx (DEV-1505): translucent backgrounds. Written by
// Scripts/engine/translucent_backgrounds_overlay.py on every application;
// edit it there.

#ifndef THIRD_PARTY_BLINK_RENDERER_CORE_CSS_RESOLVER_ARX_TRANSLUCENT_BACKGROUNDS_H_
#define THIRD_PARTY_BLINK_RENDERER_CORE_CSS_RESOLVER_ARX_TRANSLUCENT_BACKGROUNDS_H_

#include <optional>

#include "third_party/blink/renderer/core/css/arx_transparent_page.h"
#include "third_party/blink/renderer/core/css/style_color.h"
#include "third_party/blink/renderer/core/dom/document.h"
#include "third_party/blink/renderer/core/dom/element.h"
#include "third_party/blink/renderer/core/dom/flat_tree_traversal.h"
#include "third_party/blink/renderer/core/html_names.h"
#include "third_party/blink/renderer/core/style/computed_style.h"
#include "third_party/blink/renderer/core/style/filter_operation.h"
#include "third_party/blink/renderer/core/style/filter_operations.h"
#include "third_party/blink/renderer/platform/geometry/length.h"
#include "third_party/blink/renderer/platform/heap/garbage_collected.h"

namespace blink {{

// A form control or a widget with a control's role.
inline bool ArxIsControl(const Element& element) {{
  if ({_tags(CONTROL_TAGS)}) {{
    return true;
  }}
  const AtomicString& role = element.FastGetAttribute(html_names::kRoleAttr);
  for (const char* control : {{{_roles(CONTROL_ROLES)}}}) {{
    if (role == control) {{
      return true;
    }}
  }}
  return false;
}}

// An embedded document's box: what's in it is its own page.
inline bool ArxIsEmbed(const Element& element) {{
  return {_tags(EMBED_TAGS)};
}}

// An overlay by its markup or the top layer.
inline bool ArxIsOverlay(const Element& element) {{
  if (element.IsInTopLayer() || element.HasTagName(html_names::kDialogTag) ||
      element.FastHasAttribute(html_names::kPopoverAttr) ||
      element.localName() == "details-menu" ||
      element.FastGetAttribute(html_names::kAriaModalAttr) == "true") {{
    return true;
  }}
  const AtomicString& role = element.FastGetAttribute(html_names::kRoleAttr);
  for (const char* overlay : {{{_roles(OVERLAY_ROLES)}}}) {{
    if (role == overlay) {{
      return true;
    }}
  }}
  return false;
}}

// A header by its markup: it keeps the header factor wherever it sits.
inline bool ArxIsHeader(const Element& element) {{
  if (element.HasTagName(html_names::kHeaderTag) ||
      element.HasTagName(html_names::kNavTag)) {{
    return true;
  }}
  const AtomicString& role = element.FastGetAttribute(html_names::kRoleAttr);
  return role == "banner" || role == "navigation";
}}

inline bool ArxSpansWhole(const Length& length) {{
  return length.IsPercent() && length.Percent() >= 100;
}}

enum class ArxBox {{ kInFlow, kBar, kFloating }};

// How a box sits: in the flow, as a bar the page scrolls under, or floating
// over the page. Works on a builder and on a resolved style alike.
template <typename Style>
ArxBox ArxBoxOf(const Style& style) {{
  const bool raised =
      !style.HasAutoZIndex() && style.ZIndex() >= {OVERLAY_Z_INDEX};
  switch (style.GetPosition()) {{
    case EPosition::kSticky:
      return ArxBox::kBar;
    case EPosition::kFixed: {{
      const bool across = (!style.Left().IsAuto() && !style.Right().IsAuto()) ||
                          ArxSpansWhole(style.Width());
      const bool down = (!style.Top().IsAuto() && !style.Bottom().IsAuto()) ||
                        ArxSpansWhole(style.Height());
      return across != down || !raised ? ArxBox::kBar : ArxBox::kFloating;
    }}
    case EPosition::kAbsolute:
      return raised ? ArxBox::kFloating : ArxBox::kInFlow;
    default:
      return ArxBox::kInFlow;
  }}
}}

// Whether an element, or the pseudo-element `builder` styles, is a control or
// an overlay, or sits inside one: then its background keeps its own color.
inline bool ArxKeepsOwnBackground(const ComputedStyleBuilder& builder,
                                  const Element& element,
                                  bool is_pseudo_element) {{
  if ((is_pseudo_element || !ArxIsHeader(element)) &&
      ArxBoxOf(builder) == ArxBox::kFloating) {{
    return true;
  }}
  const Document& document = element.GetDocument();
  for (const Element* current = &element;
       current && current != document.body() &&
       current != document.documentElement();
       current = FlatTreeTraversal::ParentElement(*current)) {{
    if (ArxIsControl(*current) || ArxIsOverlay(*current)) {{
      return true;
    }}
    // The element's own style is the builder, checked above.
    if (current == &element && !is_pseudo_element) {{
      continue;
    }}
    const ComputedStyle* style = current->GetComputedStyle();
    if (style && !ArxIsHeader(*current) &&
        ArxBoxOf(*style) == ArxBox::kFloating) {{
      return true;
    }}
  }}
  return false;
}}

inline bool ArxHasCorner(const LengthSize& radius) {{
  return !radius.Width().IsZero() && !radius.Height().IsZero();
}}

// A link, <summary> or <label> styled as a button.
inline bool ArxLooksLikeButton(const ComputedStyleBuilder& builder,
                               const Element& element) {{
  if (!element.HasTagName(html_names::kATag) &&
      !element.HasTagName(html_names::kSummaryTag) &&
      !element.HasTagName(html_names::kLabelTag)) {{
    return false;
  }}
  return builder.IsOriginalDisplayInlineType() &&
         (ArxHasCorner(builder.BorderTopLeftRadius()) ||
          ArxHasCorner(builder.BorderTopRightRadius()) ||
          ArxHasCorner(builder.BorderBottomLeftRadius()) ||
          ArxHasCorner(builder.BorderBottomRightRadius())) &&
         (!builder.PaddingLeft().IsZero() || !builder.PaddingRight().IsZero());
}}

// The style this one inherits from: the flat tree parent's, or for a
// pseudo-element its element's.
inline const ComputedStyle* ArxInheritedStyle(const Element& element,
                                              bool is_pseudo_element) {{
  if (is_pseudo_element) {{
    return element.GetComputedStyle();
  }}
  const Element* parent = FlatTreeTraversal::ParentElement(element);
  return parent ? parent->GetComputedStyle() : nullptr;
}}

// Whether `length` is a fixed length above 0 and at most `limit` CSS pixels.
inline bool ArxFixedAtMost(const Length& length, float limit, float zoom) {{
  return length.IsFixed() && length.Pixels() > 0 &&
         length.Pixels() <= limit * zoom;
}}

// A small graphic that paints a background, content rather than a surface: a
// color dot, a badge or an avatar's placeholder, both sides fixed at most
// {SWATCH_SIZE} CSS pixels; or a thin strip, such as a progress bar or one of
// its segments, its own fixed height or its parent's at most {STRIP_HEIGHT}.
inline bool ArxIsSwatch(const ComputedStyleBuilder& builder,
                        const Element& element,
                        bool is_pseudo_element) {{
  const float zoom = builder.EffectiveZoom();
  if (ArxFixedAtMost(builder.Width(), {SWATCH_SIZE}, zoom) &&
      ArxFixedAtMost(builder.Height(), {SWATCH_SIZE}, zoom)) {{
    return true;
  }}
  if (ArxFixedAtMost(builder.Height(), {STRIP_HEIGHT}, zoom)) {{
    return true;
  }}
  const ComputedStyle* parent = ArxInheritedStyle(element, is_pseudo_element);
  return parent && ArxFixedAtMost(parent->Height(), {STRIP_HEIGHT},
                                  parent->EffectiveZoom());
}}

// How much of its background color an element keeps.
inline float ArxTranslucentBackgroundFactor(
    const ComputedStyleBuilder& builder,
    const Element& element,
    const Element* element_or_pseudo_element) {{
  const bool is_pseudo_element =
      element_or_pseudo_element && element_or_pseudo_element != &element;
  // A site the person keeps opaque: nothing fades.
  if (ArxTransparentModeIsOff(builder)) {{
    return 1;
  }}
  // A factor the site or a Boost declares: on the element itself it wins over
  // every rule; inherited, it gives way to controls and overlays.
  const String declared_text =
      ArxTransparentProperty(builder, "{FACTOR_PROPERTY}");
  const std::optional<float> declared =
      ArxTransparentFactorValue(declared_text);
  if (declared) {{
    const ComputedStyle* inherited =
        ArxInheritedStyle(element, is_pseudo_element);
    if (!inherited ||
        ArxTransparentProperty(*inherited, "{FACTOR_PROPERTY}") !=
            declared_text) {{
      return *declared;
    }}
  }}
  const Document& document = element.GetDocument();
  const bool is_root =
      !is_pseudo_element && (&element == document.documentElement() ||
                             &element == document.body());
  if (!is_root &&
      (ArxKeepsOwnBackground(builder, element, is_pseudo_element) ||
       ArxIsSwatch(builder, element, is_pseudo_element) ||
       (!is_pseudo_element &&
        (ArxIsEmbed(element) || ArxLooksLikeButton(builder, element))))) {{
    return 1;
  }}
  if (declared) {{
    return *declared;
  }}
  // The site draws its own translucency: no automatic factors.
  if (ArxTransparentModeIsManual(builder)) {{
    return 1;
  }}
  if (is_root) {{
    return {ROOT_FACTOR}f;
  }}
  if (is_pseudo_element) {{
    return {OTHER_FACTOR}f;
  }}
  if (ArxBoxOf(builder) == ArxBox::kBar || ArxIsHeader(element)) {{
    return {HEADER_FACTOR}f;
  }}
  return {OTHER_FACTOR}f;
}}

// `color` with its alpha multiplied by `factor`, or nothing for a color to
// leave alone.
inline std::optional<StyleColor> ArxTranslucentBackgroundColor(
    const StyleColor& color,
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

// The factor for an element's background, or 1 in a document Arx doesn't show
// transparent (ArxIsTransparentPage).
inline float ArxTranslucentBackgroundFactorFor(
    const ComputedStyleBuilder& builder,
    const Element& element,
    const Element* element_or_pseudo_element) {{
  if (!ArxIsTransparentPage(element.GetDocument())) {{
    return 1;
  }}
  return ArxTranslucentBackgroundFactor(builder, element,
                                        element_or_pseudo_element);
}}

// Whether an ancestor of the element, or the element of a pseudo-element, has
// a backdrop filter: a blur inside it would sample a blurred layer again.
inline bool ArxHasBackdropFilterAbove(const Element& element,
                                      bool is_pseudo_element) {{
  const Document& document = element.GetDocument();
  for (const Element* current =
           is_pseudo_element ? &element : FlatTreeTraversal::ParentElement(element);
       current && current != document.body() &&
       current != document.documentElement();
       current = FlatTreeTraversal::ParentElement(*current)) {{
    const ComputedStyle* style = current->GetComputedStyle();
    if (style && style->HasBackdropFilter()) {{
      return true;
    }}
  }}
  return false;
}}

// Whether a box sits over other content by its own position: sticky, fixed or
// absolute, or raised by a z-index of its own where a z-index applies: a
// relatively positioned box, or a grid or flex item, static too (round 5,
// Railway's side panel). AllowsZIndex is Blink's own record of both.
template <typename Style>
bool ArxSitsOver(const Style& style) {{
  switch (style.GetPosition()) {{
    case EPosition::kSticky:
    case EPosition::kFixed:
    case EPosition::kAbsolute:
      return true;
    default:
      return style.AllowsZIndex() && !style.HasAutoZIndex();
  }}
}}

// Whether a positioned box covers the whole page both ways, as an app's
// full-window wrapper does.
inline bool ArxCoversPage(const ComputedStyle& style) {{
  if (style.GetPosition() != EPosition::kFixed &&
      style.GetPosition() != EPosition::kAbsolute) {{
    return false;
  }}
  const bool across = (!style.Left().IsAuto() && !style.Right().IsAuto()) ||
                      ArxSpansWhole(style.Width());
  const bool down = (!style.Top().IsAuto() && !style.Bottom().IsAuto()) ||
                    ArxSpansWhole(style.Height());
  return across && down;
}}

// Whether the element, or the element of a pseudo-element, paints the first
// background inside a box over other content (round 4): up to {PAINTER_DEPTH}
// ancestors that paint nothing, the nearest of them a header or sitting over
// without covering the whole page.
inline bool ArxPaintsInsideOver(const Element& element,
                                bool is_pseudo_element) {{
  const Document& document = element.GetDocument();
  const Element* current =
      is_pseudo_element ? &element : FlatTreeTraversal::ParentElement(element);
  for (int depth = 0; current && current != document.body() &&
                      current != document.documentElement() &&
                      depth < {PAINTER_DEPTH};
       ++depth, current = FlatTreeTraversal::ParentElement(*current)) {{
    const ComputedStyle* style = current->GetComputedStyle();
    if (!style || style->HasBackground()) {{
      return false;
    }}
    if (ArxIsHeader(*current) ||
        (ArxSitsOver(*style) && !ArxCoversPage(*style))) {{
      return true;
    }}
  }}
  return false;
}}

// The blur behind an element (DEV-1505 rounds 3 and 4), in CSS pixels, or 0:
// while {BLUR_PROPERTY} asks for one, an element whose background color Arx
// made fainter and that sits over other content (ArxSitsOver, a header, or
// the first box that paints inside one: ArxPaintsInsideOver), with no
// backdrop filter of its own or above it. `background` is its background
// color after the factor.
inline float ArxTranslucentBackgroundBlurFor(
    const ComputedStyleBuilder& builder,
    const Element& element,
    const Element* element_or_pseudo_element,
    const StyleColor& background) {{
  const float radius = ArxTransparentBlurRadius(builder);
  if (radius <= 0 || builder.HasBackdropFilter() ||
      !background.IsAbsoluteColor() ||
      background.GetColor().IsFullyTransparent() ||
      !ArxIsTransparentPage(element.GetDocument())) {{
    return 0;
  }}
  const bool is_pseudo_element =
      element_or_pseudo_element && element_or_pseudo_element != &element;
  const Document& document = element.GetDocument();
  if (!is_pseudo_element && (&element == document.documentElement() ||
                             &element == document.body())) {{
    return 0;
  }}
  if (ArxTranslucentBackgroundFactor(builder, element,
                                     element_or_pseudo_element) >= 1 ||
      ArxHasBackdropFilterAbove(element, is_pseudo_element)) {{
    return 0;
  }}
  const bool over = ArxSitsOver(builder) ||
                    (!is_pseudo_element && ArxIsHeader(element)) ||
                    ArxPaintsInsideOver(element, is_pseudo_element);
  return over ? radius : 0;
}}

// backdrop-filter: blur(radius).
inline FilterOperations ArxBlurFilter(float radius) {{
  FilterOperations filters;
  filters.Operations().push_back(
      MakeGarbageCollected<BlurFilterOperation>(Length::Fixed(radius)));
  return filters;
}}

}}  // namespace blink

#endif  // THIRD_PARTY_BLINK_RENDERER_CORE_CSS_RESOLVER_ARX_TRANSLUCENT_BACKGROUNDS_H_
'''

ADJUSTER_INCLUDE = '#include "third_party/blink/renderer/core/css/resolver/style_adjuster.h"\n'
HELPERS_INCLUDE = '#include "third_party/blink/renderer/core/css/resolver/arx_translucent_backgrounds.h"\n'

# The helpers the 13 Dec version inserted into style_adjuster.cc, before the uncacheable
# adjustment; remove_round_1 takes them out of a tree patched then. Never edit.
ROUND_1_ADJUSTMENT = f'''namespace {{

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
# friend. Unchanged since 13 Dec, so a tree patched then keeps it as it is.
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
# The blur goes after the factor, so it sees the faint color, and before the
# file selector's appearance, an upstream anchor outside CALL's block (DEV-1505 round 3). Here,
# not in the helpers, for the protected color getter.
BLUR_ANCHOR = "  // File selector buttons must inherent appearance base from\n"
BLUR_CALL = """  // Arx (DEV-1505): a blur behind faint bars and floating boxes.
  if (const float blur = ArxTranslucentBackgroundBlurFor(
          builder, element, element_or_pseudo_element, builder.BackgroundColor());
      blur > 0) {
    builder.SetBackdropFilter(ArxBlurFilter(blur));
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
    yield CSS_BUILD, '  "resolver/style_adjuster.h",\n', (
        '  "resolver/style_adjuster.h",\n  "resolver/arx_translucent_backgrounds.h",\n')
    yield CSS_BUILD, '  "media_query_evaluator.h",\n', (
        '  "media_query_evaluator.h",\n  "arx_transparent_page.h",\n')
    yield MEDIA_FEATURE_NAMES, '    "-webkit-transform-3d",\n', (
        '    "-webkit-transform-3d",\n'
        f'    // Arx (DEV-1556): matches while Arx shows the page transparent.\n    "{MEDIA_FEATURE}",\n')
    yield MEDIA_QUERY_PARSER, "         feature == media_feature_names::kTransform3dMediaFeature ||\n", (
        "         feature == media_feature_names::kTransform3dMediaFeature ||\n"
        "         feature == media_feature_names::kArxTransparentPageMediaFeature ||\n")
    yield MEDIA_QUERY_EVALUATOR, EVALUATOR_INCLUDE, EVALUATOR_INCLUDE + PAGE_INCLUDE
    yield MEDIA_QUERY_EVALUATOR, TRANSFORM_3D_EVAL, MEDIA_EVAL + TRANSFORM_3D_EVAL
    yield STYLE_ADJUSTER, ADJUSTER_INCLUDE, ADJUSTER_INCLUDE + HELPERS_INCLUDE
    yield STYLE_ADJUSTER, BODY, (
        "    const ComputedStyle* parent_style) {\n" + CALL +
        "  // Elements are almost never view transition scopes (i.e., we get an\n")
    yield STYLE_ADJUSTER, BLUR_ANCHOR, BLUR_CALL + BLUR_ANCHOR


def write_sources(source):
    """The helpers, a whole file rewritten on every application, so edits never double-apply."""
    (source / PAGE).write_text(PAGE_SOURCE)
    (source / HELPERS).write_text(HELPERS_SOURCE)


def remove_round_1(source):
    """Takes out the helpers the 13 Dec version inserted into `style_adjuster.cc`."""
    path = source / STYLE_ADJUSTER
    text = path.read_text()
    if ROUND_1_ADJUSTMENT + UNCACHEABLE in text:
        path.write_text(text.replace(ROUND_1_ADJUSTMENT + UNCACHEABLE, UNCACHEABLE, 1))


def apply(source):
    remove_round_1(source)
    write_sources(source)
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
