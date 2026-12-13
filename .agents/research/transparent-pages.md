# Transparent pages, forced dark and light pages, per-site customizations

11 December 2026, DEV-1505, revised 13 December. What a page with no opaque ground of its own takes in Arx, what the first version does, and notes for the ticket's parts 2 and 3. **The 13 December revision below replaces the first version's model**: the sections after it describe the 11 December version, kept for its findings on the engine, cost and coverage.

## Question

Max (10 Dec): "we basically won't render opaque page backgrounds, but will render contents". The page's own ground (html, body, the full-page wrappers sites paint instead) goes, so the window's material shows through the page card; content surfaces (cards, code blocks, dialogs, video) and every image stay. Where can that run, what does it cost, and how does it decide what is ground?

## 13 December revision: translucent backgrounds

Max (13 Dec): not "just not have a background for the page", but "a page style or page rendering adjustment that would make backgrounds on the page somewhat transparent": html and body at 5%, headers at 40%, everything else at 25%, and "not just set an opacity, but reduce the current one", so a see-through color gets fainter by the same factor and stacked backgrounds still mix, more subtly. Images, video, canvases and text are untouched.

So each element's computed `background-color` keeps its hue and has its alpha multiplied by its factor. Gradients and image layers stay as they are (an open choice: a gradient is a background too).

### Script or engine

| | Page script (computed styles) | Blink style adjustment (engine) |
| --- | --- | --- |
| Where | the app's isolated world, as now | `StyleAdjuster::RunUncacheableStyleAdjustment`, every style resolution, after the matched-properties cache |
| Content added later | on its next look (a `MutationObserver`, 200 ms to 1 s) | at once: the new element's style is resolved with it |
| `:hover`, `:focus`, other states | lost: the marked color covers the state's until the next look, and a look can't see a hover | followed: each state's style is resolved and scaled |
| Transitions and animations | jump to the marked color | run between scaled values |
| Pseudo-elements, shadow roots, frames | not reached | reached (pseudo-elements at 0.25) |
| Applying twice | needs the site's colors read with its sheet off on every look | can't: the uncacheable adjustment runs on the cascaded value each time, and is never stored in the cache |
| Blink's opacity checks (what a background hides) | see the faint color | see the faint color |
| `getComputedStyle` | reports the faint color | reports the faint color |
| Cost | a full read of up to 5000 elements' styles, with two whole-document style recalculations, per look | a branch and a multiply per element style resolution |
| Needs | nothing | an engine build |

The engine wins on every row but the last, so Chromium pages use it, and the script stays as WebKit's approximation, which has no such hook.

Why there: the matched-properties cache can hand one element's adjusted style to another (`ElementTypeForCache`), so `AdjustComputedStyle` can't depend on whether the element is the body or a header; `RunUncacheableStyleAdjustment` runs after the cache on every resolution. `FillLayerInfo` (where print economy whitens backgrounds) doesn't know the element, and changing the color only at paint would leave Blink's opacity checks believing a background still hides what's under it. The builder's color getters are protected and `StyleAdjuster` is its friend, so the read and write sit in that function itself.

### What needs an engine build

- `Scripts/engine/translucent_backgrounds_overlay.py`: `blink::features::kArxTranslucentBackgrounds` (off by default) and the adjustment. Checked: its four anchors occur once each in the 0.23.1.1 tree, it applies twice without change, and the patched `style_adjuster.cc` passes `clang++ -fsyntax-only` with the engine's own flags. Not built or run.
- `engine_bridge.mm`: `ARX_TRANSPARENT_PAGES=on` adds `--enable-features=ArxTranslucentBackgrounds` (Chromium copies feature state to renderers), and `ArxEngineTranslucentBackgroundsEnabled()` tells the app. The flag is now read by the engine, so like the other engine flags only the exact word `on` turns it on.
- `ArxEngineSetPageTransparentBackground`, from 11 December, stays: the faint root needs no white base under it.

### What changed in the app

Chromium pages get no script for transparent pages any more, and a page's base color is cleared only when the engine reports the scaling, so an engine with only the 11 December export never shows a bare canvas. WebKit pages run the new script.

### Open

- **Readability.** Max's model has no tone check: a light site in a dark window is dark text over 95% of the dark material. Dark pages darkens such a site at paint time, which helps; without it the text may not read. A tone check in Blink would have to look at the body's resolved text color as the root is styled; possible, but not in the prototype.
- **Default canvas.** A site that paints no background at all relied on the white (or dark) canvas, which now isn't there, so it shows the window with nothing over it. A base color at 5% of white or of the scheme's canvas would match the root's factor; the base color is the app's to choose (`SetPageBaseBackgroundColor` takes any color).
- **Gradients** are untouched; scaling them would need the same treatment in `CSSGradientValue`'s color stops.
- **Match site** reads the document's background color, now faint.

### 14 December: controls and overlays keep their colors

Max, after trying the built engine: the pages and header bars look good ("glassy windows look cool"), but buttons, controls and sheets fade too. Two screenshots: GitHub's "Switch branches/tags" menu with the file list showing through it, and arxbrowser.net's Download buttons washed out. These now keep their own colors (factor 1), with everything inside them:

- **Controls**: `<button>`, `<input>`, `<select>`, `<textarea>`, `<option>`, `<optgroup>`, `<progress>`, `<meter>`, and the roles button, switch, checkbox, radio, tab, slider, option, menuitem (and its checkbox and radio forms), combobox, textbox, searchbox and spinbutton.
- **A link, `<summary>` or `<label>` styled as a button**, the element alone. Blink: laid out inline before a flex or grid parent blockified it (`IsOriginalDisplayInlineType`), a rounded corner, and side padding. arxbrowser.net's buttons are `<a>` with `inline-flex`, padding and a 12px radius. The WebKit script can't see the original display, so it measures instead: rounded, padded, under half the viewport wide and at most 80 points tall.
- **Overlays**: anything in the top layer (a modal dialog, an open popover, a fullscreen element), any `<dialog>`, any `popover` element, GitHub's `<details-menu>`, the roles dialog, alertdialog, menu, listbox and tooltip, and `aria-modal="true"`.
- **Floating boxes**: a box positioned absolute or fixed with a z-index of 10 or more. A header (`<header>`, `<nav>`, banner and navigation roles) never floats, and neither does a fixed bar across or down the viewport. Blink checks both left and right set or a 100% width, and the same top to bottom; the script measures 90% of the viewport. Bars keep the header factor of 0.40. A fixed box set on all four sides, such as a modal's backdrop or shell, floats.

Blink decides "inside" with a walk up the flat tree to the body, reading each ancestor's markup and its resolved style. That's a few flag and attribute reads per ancestor on each style resolution, with nothing added to `ComputedStyle`. The script carries the answer down in document order.

The helpers moved into a whole file, `arx_translucent_backgrounds.h`, which the overlay rewrites on every application. That way changing them never applies twice over a tree that's already patched. The call in `style_adjuster.cc` is unchanged. The overlay takes the 13 December block out of a tree patched with it (`ROUND_1_ADJUSTMENT`).

Embedded pages (Max, 14 Dec: "iFrames should probably be ignored by default"; arxbrowser.net's capturecontext.dev preview read as washed out). Only the outermost main frame's document scales: Blink returns 1 for a document whose frame isn't `IsOutermostMainFrame()`, which covers iframes of any origin, fenced frames and portals. The `<iframe>`, `<frame>`, `<embed>`, `<object>` or `<fencedframe>` box keeps its own background too, so the embedded page sits on what its parent drew under it rather than on a faded one. The WebKit script was already main frame only (`forMainFrameOnly` and its own `window.top` check), and it now keeps the embed boxes as well.

Judgement calls, to check on screen:

- **Sticky and fixed header bars at 0.40** let the content scrolling under them show through. arxbrowser.net's hero text shows behind its header. Unchanged; options are a higher factor for bars, or a backdrop blur under any bar that Arx fades.

- **The z-index threshold of 10.** Dropdowns and sheets are almost always higher (Bootstrap's 1000, Tailwind's z-10 to z-50). A decorative layer at z-index 10 or more now keeps its color.
- **An absolutely positioned bar** (Tailwind UI's `absolute inset-x-0 top-0 z-50` hero header) keeps its color unless it's a `<header>` or `<nav>`. Only fixed boxes have a viewport to measure against.
- **Big link cards** still fade: Blink needs inline layout, and the script needs the size of a button. A block-level link styled as a button fades too.
- **Fixed side drawers** (top and bottom set, one side) count as bars, so they get 0.40 even when they're sheets.
- **Persistent `role="menu"`, `"listbox"` or `"textbox"` regions**, such as a nav built as a menu, a list picker or a large editor, keep their color.
- **An element whose ancestor becomes an overlay** without its subtree being styled again keeps the old factor until it's styled again. Overlays almost always render their subtree anew (display, a portal, a popover or a dialog opening).
- **GitHub's branch menu** is Primer's anchored overlay. It's covered by the dialog role or the raised absolute box, but not checked on the page.

### 14 December: sites opt in with CSS (DEV-1556)

Max: a site should be able to detect the mode, declare its own opacity and stop Arx fading automatically, and Boosts should set the same properties rather than only inject CSS or JS. There's no standard, so it's an Arx engine feature.

- **Detection: `@media (-arx-transparent-page)`.** A real media feature: it's the only way a page can tell from CSS, since `@supports` accepts any custom property. It matches while Blink would scale the document: the feature on, the outermost main frame, http(s) or file, not printing, no forced colors. Prior art: `prefers-reduced-transparency`, the user's ask in the other direction. Wiring: one entry in `media_feature_names.json5` (the vendor prefix becomes `kArxTransparentPageMediaFeature`), the parser's list of features allowed without a value, and an evaluator. It takes no value, and a value fails to parse. WebKit can't have it: a script can't add a media feature.
- **Mode: `--arx-transparent-mode: auto | manual`**, inherited, usually on `:root`, modelled on `color-scheme`: the page says how it wants to be drawn. `manual` turns the automatic factors off.
- **Factor: `--arx-transparent-factor: <number> | <percentage> | none`** on any element, clamped to 0…1, where `none` means 1. On the element itself it wins over every rule. Inherited, it replaces the automatic factors but gives way to controls, overlays, embeds and button-styled links. Blink tells "itself" from "inherited" by comparing with the inheritance parent's value.
- **Why custom properties, not `-arx-` properties.** A prefixed property needs Blink parser and computed-style work for each one. WebKit's script can't read one it doesn't know, so a Boost would need two spellings. A custom property needs no parser work: Blink reads it in the style adjustment (`GetVariableData`), the script reads it with `getComputedStyle`, cascades and `!important` work, and inheritance gives the subtree rule for free. The price is that `@supports` can't detect it, which the media feature covers, and that the names live in the page's own namespace, where `--arx-` is unlikely to clash.

The page predicate and the property parsing are a whole file, `core/css/arx_transparent_page.h`, shared by the evaluator and the style helpers.

## What the engines allow

### Chromium

Two layers are opaque under a page even when its document paints nothing:

1. **Blink's base background.** `LocalFrameView` paints a base color, white unless the `WebView`'s base background color says otherwise, under the root element. `WebContents::SetPageBaseBackgroundColor(std::optional<SkColor>)` sets it; `WebContentsImpl` keeps the value and sends it to every new `RenderView` through the page broadcast (`content/browser/web_contents/web_contents_impl.cc`, `SetPageBaseBackgroundColor`), so it survives navigations and process swaps.
2. **The view's background.** `RenderWidgetHostViewBase::SetBackgroundColor` accepts only fully opaque or fully transparent colors. On a change of opacity it tells the renderer (`SetBackgroundOpaque`), and `RenderWidgetHostViewMac::UpdateBackgroundColor` clears the `NSView`'s background layer and the browser compositor's color. `RenderWidgetHostViewMac::GetBackgroundColor` still answers white for transparent, but only as the color to show before the first frame (crbug.com/735407). Each new main-frame view starts with the default, so it has to be set again after `RenderFrameHostChanged` and `RenderViewReady`. This is what Electron's `transparent` windows and `setBackgroundColor('#00000000')` do on macOS.

Arx's engine bridge had neither (`ChromiumBridge.h` exposes the page's colors, `page_colors`, read-only). **An engine change is unavoidable** for Chromium pages: one optional export, `ArxEngineSetPageTransparentBackground(page, transparent)`, about 40 lines in `engine_bridge.mm` and one line in `overlay.EXTRA_EXPORTS`. It changes nothing until the app calls it, and the app calls it only with the flag on.

Everything else runs without an engine change: the engine already runs one app script per page in the translation world of each document as it commits (`ArxEngineSetPageDocumentStartScript`, DEV-1019, which Hide Element's sheet uses). Transparent pages share it: `ChromiumRuntime.setDocumentStartScripts(_:on:)` gives a page both scripts, each in its own `try` block.

### WebKit

`WKWebView` on macOS has no public opacity switch. `drawsBackground` through key-value coding (answered by `-[WKWebView _setDrawsBackground:]`) has been the standard way for years; Arx checks that the selector exists before setting it. `underPageBackgroundColor` (public since macOS 12) colors the overscroll area; Arx reads it for Match site, so it stays the site's. The script is a `WKUserScript` at document start in the page's `arx-scripts` content world, main frame only.

## Where the rule runs

A **page script that reads computed styles, writing through an adopted stylesheet**. A user stylesheet alone can't do it: whether a `div` is the page's ground depends on its box (full width, most of the viewport) and its color against the page's, which selectors can't see. An engine-side rule (Blink paint) could, but it means a Blink overlay, a rebuild for every tweak, and nothing for WebKit pages.

The script marks ground elements with `data-arx-transparent` and adopts a constructed sheet whose rules sit in a cascade layer: `!important` declarations in a layer win over unlayered `!important` ones whatever their specificity, so a site's `#app { background: #fff !important }` loses (the WebKit test fixture checks it). Only a site's inline `style="… !important"` still wins. A constructed, adopted sheet isn't stopped by a content security policy, as Hide Element's isn't.

## The heuristic

`TransparentPageStyles.core`'s `classify`, in order:

| Element | Decision |
| --- | --- |
| `img`, `picture`, `video`, `canvas`, `svg`, `iframe`, `embed`, `object`, `audio` | kept: media |
| any `url()`, `image-set()` or other image in `background-image` | kept: images are never removed |
| no opaque color (alpha under 0.95) and no fully opaque gradient | nothing to clear; looked into. Scrims and subtle see-through gradients stay |
| `html`, `body` | cleared: color, and the gradient too when it is fully opaque |
| `pre`, `code`, tables, controls, `dialog`, `details`, `figure`, `blockquote` | kept: content |
| `role=dialog`, `alertdialog`, `aria-modal=true` | kept: dialog |
| `position: fixed` or `sticky` | kept (a bar the page scrolls under), unless it covers the whole viewport at z-index 0 or below: a backdrop layer, cleared |
| a border radius or a box shadow | kept: card |
| under 90% of the viewport's width | kept: narrow, a column or a sidebar |
| the page's color is known | cleared when its color is within 8 per channel of the page's, otherwise kept: a band of another color (a dark hero or footer) |
| the page's color isn't known yet | cleared when it's at least 60% of the viewport's height and no more than 4 levels below body: the full-page container, whose color becomes the page's |
| anything else | kept |

The walker visits html, body and at most 400 elements, six levels below body, breadth first; it never looks inside a kept element. It reads the site's own colors with its sheet disabled, so a second look sees what the site draws.

Not handled in the first version: grounds painted by `::before`/`::after` pseudo-elements, by `box-shadow` spreads, or by a `background` on a shadow root's host inside a web component; colors in color spaces `getComputedStyle` keeps as written (`oklch()`, `lab()`, `color()`), which are left alone; and an element whose ground is an image (never removed, by the ticket).

## Readability

Text keeps the site's color. Two rules keep it readable:

1. **The tone check.** The script applies only when the body's text color reaches 4.5:1 contrast (WCAG AA) over an approximation of the see-through card in the page's appearance (`prefers-color-scheme`): rgb(236, 236, 238) light, rgb(30, 30, 32) dark. A light site in a dark window, or a dark site in a light one, keeps its ground entirely. Mid-gray text fails both.
2. **The card's ground.** The page card goes see-through (`BrowserPageSeeThroughKey`), exactly as an empty page's: in light appearance the window material's Empty page strength of the space's page color, in dark a shade of black over the window. So the page doesn't sit on the raw desktop blur.

Known gaps: a strongly tinted space theme moves the real ground away from the approximation; an Arx space whose appearance differs from the page's `prefers-color-scheme` (if one can) would misjudge; and with Dark pages on, Blink's forced darkening paints a light site dark without changing its computed styles, so in a dark window the tone check sees dark text and leaves such a site opaque. That last one is the right result for now (the darkened ground stays); combining the two is part 2's work.

## Cost

- **Compositing.** A transparent root layer can't be treated as opaque: the compositor blends the page over the window instead of drawing it straight, and the window's material behind it is a live `NSVisualEffectView` blur, which macOS redraws when the window moves or what's behind it changes. On Apple silicon this is the same cost an empty page's see-through card already has. macOS has drawn grayscale text since 10.14, so losing subpixel antialiasing over a non-opaque layer costs nothing here. Scrolling the page itself is unchanged: the content layers stay as they were. To be measured with `make benchmark` and `make perf-gate ARGS='--compare …'` once the engine is built (scrolling a long article, transparent against not).
- **The script.** One pass reads computed styles and boxes of at most 402 elements (one style recalculation and one layout, both usually done already) and toggles its sheet twice. It runs at `DOMContentLoaded`, `load`, `pageshow`, on resize, on an appearance change, and on DOM changes at most every 200 ms for the first 15 seconds and every second after. A page that animates classes for ever costs one pass a second.
- **First paint.** The script decides once the body has parsed, so a page can show its own ground for the first frame or two before it clears. Clearing html and body at document start would flash the other way on a page that fails the tone check. To be judged on screen.

## Little Arx, Peek, split view, Page PiP, Reduce Transparency

- **Main window and split view**: each pane is a `ViewerItemView`, whose page surface makes its card see-through. Covered.
- **Little Arx**: a `ViewerItemView` in a `browserPageCard`. Covered.
- **Page PiP**: its card is already see-through (`PagePictureInPictureWindow`). Covered.
- **Peek**: a `ViewerItemView` without a page card; its ground stays the space's page color, solid. A transparent page in Peek reads as the site on Arx's page color. Making Peek's card see-through is a follow-up if Max wants it.
- **Reduce Transparency**: the card keeps its solid ground, the space's page color, which the tone check's approximations are close to. Covered, cheaply.
- **Not covered yet**: full screen (the page card is edge to edge; what shows through is the window's background, to check), Increase Contrast (should probably turn transparency off), printing (Chromium prints with the page's own backgrounds off by default, so unaffected), DevTools, extension popups and Chrome's own pages (never `Page`s), PDF, image and media documents (the script skips them), and pages in iframes (top frame only).

## Part 2: forced dark and light pages (notes only)

Arx today (DEV-1020, DEV-1077): Dark pages is Off, With theme or Always, with per-site exceptions per profile. Chromium pages get Blink's own forced darkening (`force_dark_mode_enabled`, the auto dark mode Android's night mode uses), skipped for a site whose `color-scheme` includes dark or whose dark theme comes from `prefers-color-scheme` rules. WebKit pages get Arx's own darkening (`WebKitPage+DarkPages.swift`): a stylesheet from Arx's world that inverts the page and turns its hues back, inverting images, video, canvases and frames again, and leaves a page with a dark look of its own alone. The two engines' dark pages therefore look different on the same site, which the comparison should show. There is no forced *light* mode.

To compare with Yab and Ardia on the fixed site list (screenshots, owed to a screen round): Blink's algorithm inverts lightness in HSL-ish space per color and leaves images alone unless they're classified as icons; its weak spots are brand colors and gradients going muddy, and images with white backgrounds staying white. Dark Reader-style approaches (CSS rewrite) handle those better at a large script cost. A forced light mode is the mirror for dark-only sites and is cheap with the same Blink path (`preferred_color_scheme` light, no forcing), but only sites with a light theme of their own would change.

## Part 3: per-site customizations (notes only)

Transparent pages will need per-site exceptions: a site to leave opaque, and probably a selector to clear or keep. The smallest version that fits Arx: per-profile lists, like Dark pages' off sites and Hide Element's lines (profiles are sandboxes; nothing crosses them), synced the same way those are. A shipped hidden list for known-bad sites can ride the same script as a JSON map, as Hide Element's sites do. Free-form per-site CSS is a bigger step: it is what extensions already do, and agents changing it would need the same `user`/`agent` classification as Settings rows.

## Sources

- Chromium at the engine's revision: `content/public/browser/web_contents.h` (`SetPageBaseBackgroundColor`), `content/browser/web_contents/web_contents_impl.cc`, `content/public/browser/render_widget_host_view.h`, `content/browser/renderer_host/render_widget_host_view_base.cc` (`SetBackgroundColor`), `content/browser/renderer_host/render_widget_host_view_mac.mm` (`UpdateBackgroundColor`, `GetBackgroundColor`).
- CSS Cascading and Inheritance Level 5, cascade layers and importance: https://www.w3.org/tr/css-cascade-5/#cascade-layering
- WCAG 2.2, contrast (minimum): https://www.w3.org/tr/wcag22/#contrast-minimum
- Arx: `Packages/engine/Native/document_start_bridge.h` (DEV-1019), `ElementPicker/HiddenElementStyles.swift`, `AppUI/BrowserMetrics.swift` (`BrowserPageSeeThroughKey`, `BrowserPageGround`).
