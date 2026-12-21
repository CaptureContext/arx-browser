# Site appearance: Arx's dark pages against Safari's

19 December 2026, DEV-1562. How Arx's darkening differs from Safari's on a fixed set of pages, what Safari does, and what the page looks (Original, Dark, Light and System) do about it. Transparency is a setting of its own beside the look and isn't part of this comparison.

## Question

Max (19 Dec): "our dark mode is still worse then safari, generally if site is already dark, we could effectively use 'original'". Where is it worse, and which of the differences can be fixed in one place?

## What Safari does

Safari 27.3 (14 December 2026) has Adaptive Dark Mode. Sources: [Introducing Adaptive Dark Mode](https://webkit.org/blog/18541/) and the [Safari 27.3 notes](https://webkit.org/blog/18661/) on webkit.org, and WebKit's open source at `dba7a6a77d79`, where the feature is `ENABLE(ADAPTIVE_DARK_MODE)`, named "AX custom color mode" in code.

- It doesn't darken every site. The person turns it on, and it runs only while the system is dark.
- A page that declares `color-scheme: light dark` or `dark` is left alone. `color-scheme: only light` opts a page out.
- A light page is darkened by inverting luminosity and keeping hue. Text contrast aims at WCAG 4.5:1.
- Scripts and `getComputedStyle` see the authored colors, and `prefers-color-scheme: dark` matches. The fixture run confirms both.
- The color mapping is in the closed `WebKitAdditions`. The open hooks show where it acts: `StyleAdjuster::adjustForAXCustomColorMode`, extra paint phases that collect backdrops, `shouldInvertSVGImage`, `shouldForceInvertBitmapImage`, and `axCustomColorModePageIsEffectivelyDark()`, which is Safari's own "already dark" test. `LayoutTests/adaptive-dark-mode/` has its tests.

So Safari decides per surface, from what is behind it, and has a page-level test for a page that is already dark. Blink's forced dark decides per color, with no knowledge of what the color sits on.

## What Arx does

- Chromium pages: Blink's forced dark (`force_dark_mode_enabled` with `preferred_color_scheme = kDark`), skipped for a document whose active styles hold a dark `prefers-color-scheme` theme (DEV-1077). The classifier's thresholds are constants in `dark_mode_settings_builder.cc`: a foreground is inverted when its brightness is under 150, a background when over 205, each on its own. `dark_mode_color_filter.cc` inverts lightness in LAB (`L' = min(110 − L, 100)`).
- WebKit pages (DEV-1369): Arx's stylesheet, an `invert(0.92) hue-rotate(180deg)` on the root with media inverted back, adopted when the page isn't dark already.

## Method

`Scripts/site_appearance` holds 16 pages, each marking the points to sample with `data-sample`:

| Fixture | What it is |
| --- | --- |
| 01 light only | no dark styles at all |
| 02 dark media | dark theme through `prefers-color-scheme` |
| 03 dark color-scheme | `color-scheme: light dark`, system colors |
| 04 dark class | dark through a class on `html` |
| 05 dark class, late | the class is added by script after load |
| 06 drawn dark | dark colors written straight in the sheet |
| 07 dark only, declared | `color-scheme: dark` |
| 08 dark wrapper | light `body`, a full-page dark wrapper |
| 09 mixed panels | light page with dark hero and footer |
| 10 images and icons | photo, black and white PNG and SVG icons, a logo on white, CSS background icon, mask, canvas |
| 11 images on dark | the same on a dark page |
| 12 gradients | light, colored and dark |
| 13 code blocks | a light block and a dark one on a light page |
| 14 controls and shadows | form controls, buttons, shadows |
| 15 declared dark, drawn light | `color-scheme: light dark` with light styles only (added 20 December, not in the comparison below) |
| 16 dark rules, drawn light | light styles and two `prefers-color-scheme: dark` rules, for an icon's fill and for spelling marks (added 21 December, not in the comparison below) |

`python3 -m Scripts.site_appearance.compare --out <folder> --chromium <chrome-headless-shell>` renders each page windowless and samples the marked points from the PNGs:

- `webkit-light`, `webkit-dark`: WKWebView, plain.
- `safari`: WKWebView with Adaptive Dark Mode on (`_setAXCustomColorModeEnabled:`), the engine Safari uses.
- `webkit-script`: WKWebView with a darkening script passed by `--script`.
- `blink-light`, `blink-dark`, `blink-forced`: Chromium's headless shell, the last with `forceDarkModeEnabled`. One browser per mode, started with the flags that keep it from asking or notifying anything, driven over its DevTools pipe and quit after its fixtures. The script refuses anything but the headless shell: the full Chrome for Testing is an app, and can show a keychain prompt and notifications.

Run on 19 December 2026 on macOS 27.3. Colors below are sampled pixels.

## Differences

### A light page

| Sample | Authored | Safari | Blink forced | Arx's WebKit sheet |
| --- | --- | --- | --- | --- |
| page ground | `#ffffff` | `#1f1f1f` | `#121212` | `#141314` |
| body text | `#1f2328` | `#dce0e4` | `#f0f6fd` | `#cacdd2` |
| card | `#f6f8fa` | `#232527` | `#1f2122` | `#181a1b` |
| border | `#d0d7de` | `#3c4349` | `#353b40` | `#31373d` |
| badge | `#fff3bf` | `#52471a` | `#2a2400` | `#291f00` |
| badge text | `#5c3d00` | `#f9dda8` | `#efc281` | `#cdb27f` |
| link | `#0969da` | `#4ca1ff` | `#669cff` | `#56a6ff` |

1. Blink's ground is darker and its text lighter than Safari's: `#f0f6fd` on `#121212` against `#dce0e4` on `#1f1f1f`. Higher contrast than the page had, which reads harsher.
2. Tinted surfaces lose their tint in Blink: the yellow badge becomes `#2a2400`, nearly black, where Safari keeps `#52471a`.

### Buttons and inverse surfaces

| Sample | Authored | Safari | Blink forced |
| --- | --- | --- | --- |
| primary button | `#1f6feb`, white label | `#3e84f1`, label `#1f1f1f` | unchanged |
| dark button on a light page | `#1f2328`, white label | `#dce0e4`, label `#1f1f1f` | unchanged |
| light button on a dark page | `#e6edf3`, label `#0d1117` | `#2a3035`, label `#ebeff4` | `#252a2e`, label `#fbffff` |

3. A dark button on a light page stays dark in Blink, so on the darkened page it has almost no edge: `#1f2328` on `#121212`. Safari inverts it with the page.
4. Safari also touches saturated buttons (lighter blue, dark label). Arx doesn't need to follow that one.

### Images

| Sample | Safari | Blink forced | Arx's WebKit sheet |
| --- | --- | --- | --- |
| black PNG or SVG icon on a light page | white | white | black (invisible) |
| logo on an opaque white ground | whole image inverted | left: a white box | left |
| CSS `background-image` icon, black | left black | inverted | inverted |
| photo, canvas | unchanged | unchanged | slightly shifted |

5. Arx's WebKit sheet inverts every image back, so a black icon is black on the dark page. Its photos also shift, because `invert(0.92)` twice isn't the identity.
6. Blink leaves a logo drawn on opaque white as a white box.

### Gradients and code blocks

7. Light gradients are darkened by both, Safari keeping more hue. Colored and dark gradients are unchanged in both.
8. A dark code block on a light page: Safari leaves it. Blink darkens its mid-tone syntax colors (`#569cd6` to `#2a79b1`, `#6a9955` to `#588644`), because a foreground under brightness 150 is inverted whatever it sits on. Contrast drops.

### Pages that are already dark

| Fixture | Safari | Blink forced | Arx's WebKit sheet |
| --- | --- | --- | --- |
| 02 dark media | light button and primary button only | the same, and muted text `#8b949e` to `#6d7680` | untouched |
| 04 dark class, 06 drawn dark | as 02 | muted text darker, white icons turned black, light buttons flipped | untouched |
| 05 dark class, late | as 02 | as 04 | **inverted to light** (`#d9dce1` ground) |
| 07 `color-scheme: dark` | untouched | untouched | untouched |
| 08 dark wrapper | as 02 | as 04 | **inverted to light** |

9. Blink's forcing damages a page that is already dark without declaring it: text gets darker, white icons turn black. This is the largest difference, and the one Max named. DEV-1077 covers only `prefers-color-scheme` themes.
10. Arx's WebKit sheet judged the page once, from the root's background, so a theme applied late or painted by a wrapper was inverted to light. A plain bug.

## What the looks do about it

Detection of "already dark" is one function, `PageToneScript.measure` (BrowserEngineClient): it samples the opaque backgrounds of the page's large boxes over up to six screens and reports the dark and light shares. `DrawnToneTracker` settles a reading at 60 % and holds it through small changes, so a page doesn't flip back and forth. It runs again on load, on a change of `prefers-color-scheme`, and when the root's or body's attributes or the head's sheets change, which is how late themes are seen.

- **WebKit pages**, no engine change: Dark leaves a page measured dark alone and darkens the rest; Light mirrors it. Fixes 10. Tests in `WebKitPageReadingTests`.
- **Chromium pages**, no engine change: the same measurement runs in the translation world, and a site measured dark is taken off the darkened list while Arx's windows are dark. Fixes 9 for the common case. The page is darkened until its first measurement, so a dark site flashes once per session; the site's reading is remembered for the session.
- **Chromium pages, with the engine change** (`ArxEngineSetPageTones` and `page_tones_overlay.py`, written and not built): Light and the light half of System, a dark site left alone in light windows too, and the two classifier fixes below.

### Fixes in Blink's classifier, in one place

Both are constants in `Scripts/engine/page_tones_overlay.py`, behind the engine build.

- **A foreground is inverted only where that makes it lighter** (fixes 8, and the muted text in 9). The LAB inversion maps lightness L to about 110 − L, so a foreground above L 55 comes out darker. Upstream inverts every foreground under brightness 150, which reaches L 62. The threshold becomes 128. A dark code block's syntax colors and a dark panel's muted text then stay as they are, and on a darkened light page a mid-tone text color stays too, which still reads on the dark ground.
- **Softer mapping** (1): white lands on `#1f1f1f`, Safari's ground, instead of `#121212`, and inverted text stops at L 90, so black text becomes about `#e2e2e2` where Safari gives `#dce0e4` for near-black.

The same overlay adds forced lightening, the mirror of forced darkening, for the Light looks: light foregrounds (brightness over 127) and dark backgrounds (under 90) are inverted with `L' = 100 − L`, so dark surfaces a few points apart stay apart instead of all turning white.

Forced lightening on the first engine build (19 December 2026, the fixtures drawn windowless with the tone set on every page) showed four faults, fixed in the same overlay and not built since:

- **Images went the wrong way.** Upstream's classifier skips a light image on a transparent background and inverts a dark one, whatever the filter. A white ring stayed white on the lightened ground and a black one turned white. The classifier now takes the direction, and lightening inverts only the light image on a transparent background. Each image also cached one answer for both directions; lightening keeps its own.
- **Borders came out near-black.** A border was a foreground, so a light one was inverted and a dark one left. It now goes by the element's own background: mirrored where that turns light, kept where that stays, and without one only a dark border is mirrored.
- **White labels on colored buttons turned black.** Text on a background of its own element that stays as it is now stays too.
- **Box shadows turned white.** They are left alone.

Still open there: a light border on an element with no background (an outline button on a dark page) stays light and is lost, a label inside a child of a colored button is still inverted, and text shadows and CSS masks follow the plain rules. The first two need to know the surface behind an element, which the filter isn't told.

In the app these show on fewer pages than in those renders: under Light a page is lightened only after it was measured dark, and is otherwise kept as it draws itself (`PageTone.treatment(drawn:)`).

Not done: following Safari on saturated buttons (4), inverting a dark button on a light page (3), and tint-preserving surfaces (2). Each needs Safari's per-surface model, where a color is judged against what is behind it.

### A page that declares dark and draws light

Found on 20 December 2026 while looking at Gmail, with a reconstruction of it and not the site (the next section has what Gmail's stylesheet holds): a page whose `color-scheme` is `light dark`, by its meta tag or its root's style, with light styles only, stayed light under Dark. Arx measured it light and sent the darken tone, and Blink left it alone. Upstream's `ComputedStyleBuilder::SetUsedColorScheme` gives an element whose `color-scheme` includes dark a dark used scheme and doesn't mark it forced, so painting never runs it through the darkening filter. The same page without the declaration darkened.

`page_tones_overlay.py` now marks the scheme forced for every element of a darkened document, except one whose `color-scheme` says `only`. Keep dark and both light tones force no darkening, so they don't change. This goes past Safari, which leaves every page that declares `light dark` or `dark` alone (the list above).

What it costs: a page with a real `color-scheme` dark theme (03, 07) is now run through the filter until its first measurement, like 04 and 06 are. The filter leaves dark surfaces and light text alone, so on Arx's engine that is the picture the first build gave for 04 and 11: a light button darkened, a black icon inverted to white, the rest as the page drew it. Once Arx measures the page dark it sends Keep dark and the filter is off.

Drawn windowless in Chromium 148's headless shell as a stand-in, since the change isn't built. Upstream reads forced darkening with a light preferred scheme as WebView's FORCE_DARK_ONLY, which gives a declared element exactly this state, a dark used scheme marked forced. Both declared pages of the reproduction then drew like the undeclared one (white to `#121212`, `#f6f8fc` to `#1f2123`), and all three stayed light with a dark preferred scheme alone. Fixture 15 is that case in this set. Fixture 03 kept its ground, text, link, card, border, primary button and badge to the digit; the Inverse button flipped, the black icon turned white and muted text went from 128 to 135. That shell has upstream's thresholds and no fix for white icons, so its 07 shows muted text darker and the white icon black; Arx's engine keeps both, as its render of 11 shows.

### A page with dark rules that stays light

Found on 21 December 2026: the build with the change above (build 18) still left Gmail light under Dark. Gmail's main stylesheet (`mail-static/_/ss/k=gmail.main…`, 4.3 MB, read from a cached copy of 8 December) mentions `prefers-color-scheme: dark` 675 times. All but two are inside `(forced-colors: active) and (prefers-color-scheme: dark)` queries, which never match on a Mac. The two plain ones are:

- `@media (prefers-color-scheme: dark) { .uTilhc { fill: #ababab } }`, an icon's fill
- a block that restyles the dotted underlines of spelling and grammar marks (`.ng.Asgive`, `.ng.G8OMXb`, `.ng.Q6ibn`, `.ng.UtQPtd`)

Neither changes the page's ground. DEV-1077's rule counts any `prefers-color-scheme: dark` rule that applies as the document's own dark theme and drops forced darkening for it, so Gmail was asked for a dark theme, applied those two rules and was left light. The stylesheet's only `color-scheme` declarations are on three inner classes. Whether the document carries a `color-scheme` meta tag wasn't read: Gmail's page was never opened for this, and no cached copy of the document was readable.

A sharper rule in Blink wouldn't settle it. Any rule there is a guess from the styles: a theme made of two custom properties is as small as Gmail's two rules, and a cookie banner with a dark variant sets backgrounds. Arx already measures what the page draws, so the measurement decides. A page measured light under Dark, at least 60% of its ground light with the dark scheme applied, gets a sixth tone, Darken, drawn light (`PageTreatment.darkenDrawnLight`, `PageTone::kDarkenDrawnLight`), which keeps forced darkening over the document's dark rules. An unmeasured page keeps DEV-1077's guess, so a real dark theme still never shows through the filter before its first measurement. A page measured dark is kept, as before. A page that settles neither way (mixed panels, mostly pictures) keeps the guess too. Only a reading taken under Dark counts: when a site's tone becomes Dark, from the Light look or from System at dusk, a light reading it had is forgotten and the site is measured again, since a site with a real dark theme draws light until it is asked for it.

How Blink is told is in `Packages/engine/Native/README.md`: forced darkening and a dark preferred scheme with a light root scrollbar scheme, three existing web preferences. The alternative, a web preference of its own, means `web_preferences.mojom`, its traits, `WebSettings` and `settings.json5`; it would say the same and was left for a day with a build to check it on.

What it costs:

- Every light page under Dark gets one more settings update, when its first measurement sends the new tone. It paints the same, since such a page has no dark rules to keep the forcing from.
- The dark scheme is still asked for, so a real dark theme that loads after a first light measurement (a stylesheet slower than 250 ms) is drawn through the filter until the next measurement reads it dark. Before this, DEV-1077 took the forcing off the moment the stylesheet applied.
- Frames of such a page lose DEV-1077's guess with it, since the tone is the page's. An embedded widget with a real dark theme is then drawn through the filter.
- A site measured light is remembered as light, so its later pages start darkened.

Drawn windowless in Chromium 148's headless shell, which has no DEV-1077 rule and so stands for both states. Fixture 16 with a dark preferred scheme alone is drawn light to the digit (page `#ffffff`, text `#1f2328`): what build 18 does to Gmail. With forced darkening too it is drawn dark (page `#121212`, text `#f0f6fd`, card `#1f2122`): what the new tone asks for. `PageToneScript.measure`, run in that shell with a dark scheme, reads fixture 16 as light 1.0 and dark 0, fixture 02 (a real `prefers-color-scheme` theme) as dark 1.0, and 03 as dark 1.0.

### An option for WebKit pages

WebKit's own Adaptive Dark Mode can be turned on per web view (`-[WKPreferences _setAXCustomColorModeEnabled:]`, with `-[WKWebpagePreferences _setForceDisableAXCustomColorMode:]` per navigation). It gives Safari's result exactly, images and buttons included (3, 5, 6). It is SPI, works only while the view is dark, and has no light counterpart, so Arx's sheet would stay as the fallback and for Light. Not done: Max's call.

## Not verified

- The Blink column is Chromium 148's headless shell, not Arx's engine (159), and has no DEV-1077 skip. The classifier code read in the 159 tree is the same, but no Arx engine render was compared.
- Nothing here was looked at in a window: the renders are windowless, and no screenshots of the app were taken.
- The CSS mask sample is unreliable in WebKit (`file://` masks are blocked).
- Safari's mapping is closed source; the numbers are measurements of 27.3, not a specification.
- Darkening a page that declares dark was built into build 18 and its fixtures drew dark windowless; whether Gmail declares dark at all is unknown, and it stayed light for another reason (the section above).
- Darken, drawn light is not built or run on Arx's engine. Gmail's stylesheet was read from a cached copy, not the live site, and Gmail's own Dark theme, a picture theme and its Chat and Meet frames weren't looked at. A Gmail with a picture theme may be measured as neither light nor dark, and then keeps DEV-1077's guess and stays light.
- The engine was built once with the first version of the overlay, and its fixtures were drawn windowless: forced darkening looked as designed, forced lightening had the four faults above. Their fixes apply on top of that tree and pass `clang++ -fsyntax-only` with the engine's flags; they have not been built or run.
