# Transparent pages, forced dark and light pages, per-site customizations

11 December 2026, DEV-1505. What a page with no opaque ground of its own takes in Arx, what the first version does, and notes for the ticket's parts 2 and 3.

## Question

Max (10 Dec): "we basically won't render opaque page backgrounds, but will render contents". The page's own ground (html, body, the full-page wrappers sites paint instead) goes, so the window's material shows through the page card; content surfaces (cards, code blocks, dialogs, video) and every image stay. Where can that run, what does it cost, and how does it decide what is ground?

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
