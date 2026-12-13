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

Blink is shared code without a Mac guard here; Arx builds only for the Mac. If an anchor changes,
the build stops.
"""
from .overlay import replace_once

FEATURES_HEADER = "third_party/blink/public/common/features.h"
FEATURES_SOURCE = "third_party/blink/common/features.cc"
STYLE_ADJUSTER = "third_party/blink/renderer/core/css/resolver/style_adjuster.cc"
HELPERS = "third_party/blink/renderer/core/css/resolver/arx_translucent_backgrounds.h"
CSS_BUILD = "third_party/blink/renderer/core/css/build.gni"

ROOT_FACTOR = 0.05
HEADER_FACTOR = 0.40
OTHER_FACTOR = 0.25
# The z-index from which a positioned box floats over the page as an overlay.
OVERLAY_Z_INDEX = 10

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


HELPERS_SOURCE = f'''// Arx (DEV-1505): translucent backgrounds. Written by
// Scripts/engine/translucent_backgrounds_overlay.py on every application;
// edit it there.

#ifndef THIRD_PARTY_BLINK_RENDERER_CORE_CSS_RESOLVER_ARX_TRANSLUCENT_BACKGROUNDS_H_
#define THIRD_PARTY_BLINK_RENDERER_CORE_CSS_RESOLVER_ARX_TRANSLUCENT_BACKGROUNDS_H_

#include <optional>

#include "base/feature_list.h"
#include "third_party/blink/public/common/features.h"
#include "third_party/blink/renderer/core/css/style_color.h"
#include "third_party/blink/renderer/core/dom/document.h"
#include "third_party/blink/renderer/core/dom/element.h"
#include "third_party/blink/renderer/core/dom/flat_tree_traversal.h"
#include "third_party/blink/renderer/core/frame/local_frame.h"
#include "third_party/blink/renderer/core/html_names.h"
#include "third_party/blink/renderer/core/style/computed_style.h"
#include "third_party/blink/renderer/platform/geometry/length.h"
#include "third_party/blink/renderer/platform/weborigin/kurl.h"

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

// How much of its background color an element keeps.
inline float ArxTranslucentBackgroundFactor(
    const ComputedStyleBuilder& builder,
    const Element& element,
    const Element* element_or_pseudo_element) {{
  const bool is_pseudo_element =
      element_or_pseudo_element && element_or_pseudo_element != &element;
  const Document& document = element.GetDocument();
  if (!is_pseudo_element && (&element == document.documentElement() ||
                             &element == document.body())) {{
    return {ROOT_FACTOR}f;
  }}
  if (ArxKeepsOwnBackground(builder, element, is_pseudo_element) ||
      (!is_pseudo_element &&
       (ArxIsEmbed(element) || ArxLooksLikeButton(builder, element)))) {{
    return 1;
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

// The factor for an element's background, or 1 while
// kArxTranslucentBackgrounds is off, outside the outermost main frame (an
// iframe, a fenced frame or a portal keeps its own) and outside http(s) and
// file documents.
inline float ArxTranslucentBackgroundFactorFor(
    const ComputedStyleBuilder& builder,
    const Element& element,
    const Element* element_or_pseudo_element) {{
  static const bool enabled =
      base::FeatureList::IsEnabled(features::kArxTranslucentBackgrounds);
  if (!enabled) {{
    return 1;
  }}
  const Document& document = element.GetDocument();
  const LocalFrame* frame = document.GetFrame();
  if (!frame || !frame->IsOutermostMainFrame()) {{
    return 1;
  }}
  const KURL& url = document.Url();
  if (document.Printing() || document.InForcedColorsMode() ||
      !(url.ProtocolIsInHttpFamily() || url.IsLocalFile())) {{
    return 1;
  }}
  return ArxTranslucentBackgroundFactor(builder, element,
                                        element_or_pseudo_element);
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
    yield STYLE_ADJUSTER, ADJUSTER_INCLUDE, ADJUSTER_INCLUDE + HELPERS_INCLUDE
    yield STYLE_ADJUSTER, BODY, (
        "    const ComputedStyle* parent_style) {\n" + CALL +
        "  // Elements are almost never view transition scopes (i.e., we get an\n")


def write_sources(source):
    """The helpers, a whole file rewritten on every application, so edits never double-apply."""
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
