import Foundation

/// Transparent pages on WebKit pages (DEV-1505; Max, 13 Dec 2026): every background color paints
/// fainter, keeping its hue, with its own alpha multiplied by a factor, so the page card behind
/// the page shows through and stacked backgrounds still blend, only more faintly.
///
/// The factors (``rootFactor``, ``headerFactor``, ``otherFactor``) are Chromium's, where Blink
/// scales the computed color in its style adjustment (`translucent_backgrounds_overlay.py`) and
/// follows every change by itself. WebKit has no such hook, so this script approximates it from
/// the app's own isolated world of each top-level http(s) or file document: it reads each
/// element's computed background color with its own sheet off, groups the faint colors, marks
/// each element with ``attribute`` and its group, and adopts a constructed sheet that sets each
/// group's color in a cascade layer, so it wins over the site's own `!important` rules. It looks
/// again as the document changes, at most every 200 ms for the first 15 seconds and every second
/// after, and on resize, `pageshow` and appearance changes.
///
/// Controls and overlays keep their own colors, with everything inside them (Max, 14 Dec 2026:
/// "buttons, different controls and sheets also become semi-transparent … we shouldn't reduce
/// it's opacity"), by Blink's rules: form controls and control roles, a link, `<summary>` or
/// `<label>` styled as a button, dialogs, popovers, menus, listboxes, tooltips and anything in the
/// top layer, and a positioned box with a z-index of ``overlayZIndex`` or more that isn't a header
/// or a fixed bar across or down the viewport. Where Blink reads the style, the script measures:
/// a fixed bar spans 90% of the viewport one way, and a link styled as a button is smaller than
/// half the viewport's width and ``buttonHeight`` tall, whatever its display.
///
/// Like Blink, only the top-level document scales (Max, 14 Dec 2026: "iFrames should probably be
/// ignored by default"): the script runs in the main frame only, and an `<iframe>`, `<frame>`,
/// `<embed>` or `<object>` box keeps its own background.
///
/// A site or a Boost takes part with the custom properties Blink reads (DEV-1556): ``modeProperty``
/// (`manual`: no automatic factors) and ``factorProperty`` (a number, a percentage or `none`, set on
/// an element itself winning over every rule, inherited giving way to controls and overlays). The
/// `@media (-arx-transparent-page)` feature is Blink's alone: a script can't add a media feature.
///
/// Round 3 (Max, 14 Dec 2026): ``modeProperty`` `off`, which the app's Boost sheet sets for a site
/// whose page look is Dark or Light, keeps the document opaque: nothing fades, and a root that
/// paints nothing takes the body's color, or the page's canvas color, since the view draws no
/// background of its own. ``blurProperty`` on the root, which the sheet sets while the blur is on,
/// gives a faint element over other content (sticky, fixed, absolute, or a header) a backdrop blur
/// of that radius, unless it or an ancestor has one already, as Blink does. Round 4: so does the
/// first box that paints inside a box over other content, up to ``painterDepth`` ancestors that
/// paint nothing below it, unless that box covers the whole page both ways; and a relatively
/// positioned box with a z-index of its own sits over other content too (Railway's panel and
/// toolbar paint their backgrounds on an in-flow child). Round 5: so does a grid or flex item with a
/// z-index of its own, static or not, as Railway's side panel is.
///
/// Round 7 (Max, 15 Dec 2026: GitHub's language dots faded): a small solid shape keeps its own
/// color, as it's content rather than a surface: a box at most ``swatchSize`` both ways, such as a
/// color dot, a badge or an avatar's placeholder, or a thin strip, its own height or its parent's
/// at most ``stripHeight``, such as a language bar and its segments. Blink reads the same sizes
/// from fixed `width` and `height`; the script reads the box as laid out, so its small box also
/// has no elements inside.
///
/// What the script can't follow, unlike Blink: a color a state brings (`:hover`, `:focus`), which
/// the marked color covers until the next look; pseudo-elements; shadow roots; and frames.
/// Images, gradients, video, canvases, text, borders and shadows are untouched; a PDF, image or
/// media document is left alone.
public enum TransparentPageStyles {
	/// The attribute that marks an element whose background is faint, with its color's group.
	public static let attribute: String = "data-arx-transparent"

	/// The selector of the sheet's first, empty rule, by which the script finds its sheet again.
	public static let marker: String = "arx-transparent-pages"

	/// How much of its background color the root element and body keep.
	public static let rootFactor: Double = 0.05

	/// How much a header keeps: `<header>`, `<nav>`, `role="banner"` or `role="navigation"`, and
	/// any fixed or sticky box, which the page scrolls under.
	public static let headerFactor: Double = 0.40

	/// How much every other element keeps.
	public static let otherFactor: Double = 0.25

	/// The z-index from which a positioned box floats over the page as an overlay, and keeps its
	/// own color.
	public static let overlayZIndex: Int = 10

	/// The custom property a site sets, usually on `:root`, to draw its own translucency:
	/// `manual` turns Arx's automatic factors off; `auto` is the default.
	public static let modeProperty: String = "--arx-transparent-mode"

	/// The custom property that sets an element's factor: a number from 0 to 1, a percentage, or
	/// `none` (1). Boosts write it for a picked element.
	public static let factorProperty: String = "--arx-transparent-factor"

	/// How many ancestors that paint nothing a blurred box may sit under, below the box over the
	/// page; Blink's overlay matches it.
	public static let painterDepth: Int = 3

	/// The custom property that asks for a blur behind faint bars and floating boxes, in CSS
	/// pixels (DEV-1505 round 3).
	public static let blurProperty: String = "--arx-transparent-blur"

	/// The tallest a link, `<summary>` or `<label>` styled as a button is, in points.
	public static let buttonHeight: Double = 80

	/// The largest a small solid shape is both ways, in CSS pixels, to keep its own color
	/// (round 7); Blink's overlay matches it.
	public static let swatchSize: Int = 32

	/// The tallest a thin strip is, or the strip a segment sits in, in CSS pixels, to keep its own
	/// color (round 7); Blink's overlay matches it.
	public static let stripHeight: Int = 12

	/// The heuristic, plain functions with no DOM: `parseColor(text)`, `factor(descriptor)`,
	/// `scaled(color, factor)` and `css(groups)`. Tests evaluate it on its own.
	///
	/// `factor` takes `tag`, `role`, `isRoot` (html or body) and `position`, and answers the
	/// factor for its background. More of the descriptor says whether it keeps its own color, 1:
	/// `inside` (an ancestor holds, see `holds`), `zIndex` (a number or null), `across` and `down`
	/// (a fixed box spans the viewport that way), `overlay` (in the top layer, a popover or
	/// `aria-modal`) and `button` (a link styled as a button, measured). `declared` is a factor the
	/// page declares (see `factorValue`), `declaredOwn` whether it's set on the element itself
	/// rather than inherited, and `manual` whether the page draws its own translucency. `scaled` multiplies a parsed color's alpha, so a color that's
	/// already see-through gets fainter by the same factor, and answers null for one with nothing
	/// to scale. `css` writes the sheet for `[[group, rgba], …]`.
	public static let core: String = #"""
	const ROOT_FACTOR = \#(rootFactor);
	const HEADER_FACTOR = \#(headerFactor);
	const OTHER_FACTOR = \#(otherFactor);
	const OVERLAY_Z_INDEX = \#(overlayZIndex);
	const HEADERS = new Set(['header', 'nav']);
	const HEADER_ROLES = new Set(['banner', 'navigation']);
	const CONTROL_TAGS = new Set(['button', 'input', 'select', 'textarea', 'option', 'optgroup', 'progress', 'meter']);
	const CONTROL_ROLES = new Set(['button', 'switch', 'checkbox', 'radio', 'tab', 'slider', 'option', 'menuitem', 'menuitemcheckbox', 'menuitemradio', 'combobox', 'textbox', 'searchbox', 'spinbutton']);
	const OVERLAY_TAGS = new Set(['dialog', 'details-menu']);
	const OVERLAY_ROLES = new Set(['dialog', 'alertdialog', 'menu', 'listbox', 'tooltip']);
	const BUTTON_TAGS = new Set(['a', 'summary', 'label']);
	const EMBED_TAGS = new Set(['iframe', 'frame', 'embed', 'object']);

	const parseColor = (text) => {
		if (!text) return null;
		const value = String(text).trim().toLowerCase();
		if (value === 'transparent') return { r: 0, g: 0, b: 0, a: 0 };
		const match = value.match(/^rgba?\(([^)]*)\)$/);
		if (!match) return null;
		const parts = match[1].split(/[\s,\/]+/).filter(Boolean);
		if (parts.length < 3) return null;
		const channel = (part) => part.endsWith('%') ? parseFloat(part) * 2.55 : parseFloat(part);
		const alpha = parts.length > 3
			? (parts[3].endsWith('%') ? parseFloat(parts[3]) / 100 : parseFloat(parts[3]))
			: 1;
		const color = { r: channel(parts[0]), g: channel(parts[1]), b: channel(parts[2]), a: alpha };
		return [color.r, color.g, color.b, color.a].every(Number.isFinite) ? color : null;
	};

	const tagOf = (descriptor) => String(descriptor.tag || '').toLowerCase();
	const roleOf = (descriptor) => String(descriptor.role || '').toLowerCase();
	const isHeader = (descriptor) => HEADERS.has(tagOf(descriptor)) || HEADER_ROLES.has(roleOf(descriptor));
	const isControl = (descriptor) => CONTROL_TAGS.has(tagOf(descriptor)) || CONTROL_ROLES.has(roleOf(descriptor));
	const isOverlay = (descriptor) => !!descriptor.overlay || OVERLAY_TAGS.has(tagOf(descriptor)) || OVERLAY_ROLES.has(roleOf(descriptor));

	// How a box sits: 'flow', 'bar' (the page scrolls under it) or 'floating' over the page.
	const box = (descriptor) => {
		const raised = Number.isFinite(descriptor.zIndex) && descriptor.zIndex >= OVERLAY_Z_INDEX;
		switch (descriptor.position) {
			case 'sticky': return 'bar';
			case 'fixed': return !!descriptor.across !== !!descriptor.down || !raised ? 'bar' : 'floating';
			case 'absolute': return raised ? 'floating' : 'flow';
			default: return 'flow';
		}
	};

	// Whether an element keeps its own color and hands that to everything inside it.
	const holds = (descriptor) => !descriptor.isRoot && (!!descriptor.inside || isControl(descriptor) ||
		isOverlay(descriptor) || (!isHeader(descriptor) && box(descriptor) === 'floating'));

	// A declared factor's text as a number from 0 to 1, or null.
	const factorValue = (text) => {
		const value = String(text == null ? '' : text).trim().toLowerCase();
		if (!value) return null;
		if (value === 'none') return 1;
		const percentage = value.endsWith('%');
		const number = percentage ? value.slice(0, -1) : value;
		if (!/^[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$/.test(number)) return null;
		const parsed = parseFloat(number) / (percentage ? 100 : 1);
		return Number.isFinite(parsed) ? Math.min(1, Math.max(0, parsed)) : null;
	};

	const factor = (descriptor) => {
		// A site kept opaque: nothing fades.
		if (descriptor.off) return 1;
		const declared = Number.isFinite(descriptor.declared) ? descriptor.declared : null;
		if (declared !== null && descriptor.declaredOwn) return declared;
		if (!descriptor.isRoot) {
			if (holds(descriptor)) return 1;
			if (descriptor.button && BUTTON_TAGS.has(tagOf(descriptor))) return 1;
			if (EMBED_TAGS.has(tagOf(descriptor))) return 1;
			if (descriptor.swatch) return 1;
		}
		if (declared !== null) return declared;
		if (descriptor.manual) return 1;
		if (descriptor.isRoot) return ROOT_FACTOR;
		if (box(descriptor) === 'bar' || isHeader(descriptor)) return HEADER_FACTOR;
		return OTHER_FACTOR;
	};

	// The blur radius `text` asks for, in pixels, 0 to 64; 0 for none.
	const blurRadius = (text) => {
		const value = String(text == null ? '' : text).trim().toLowerCase().replace(/px$/, '').trim();
		if (!/^[+-]?(\d+\.?\d*|\.\d+)$/.test(value)) return 0;
		return Math.min(64, Math.max(0, parseFloat(value)));
	};

	// Whether a box sits over other content by its own position: sticky, fixed or absolute, or
	// raised by a z-index of its own where a z-index applies: a relatively positioned box, or a
	// grid or flex item, static too (`descriptor.zItem`, round 5).
	const sitsOver = (descriptor) => ['sticky', 'fixed', 'absolute'].includes(descriptor.position) ||
		((descriptor.position === 'relative' || !!descriptor.zItem) && Number.isFinite(descriptor.zIndex));

	// Whether a faint element blurs what's behind it: over other content, or the first box that
	// paints inside one (`descriptor.insideOver`), with no backdrop filter of its own or above it.
	// `descriptor.blurred` says an ancestor has one.
	const blurs = (descriptor, by) => !descriptor.isRoot && by < 1 && !descriptor.ownBackdrop && !descriptor.blurred &&
		(sitsOver(descriptor) || isHeader(descriptor) || !!descriptor.insideOver);

	const scaled = (color, by) => {
		if (!color || !(color.a > 0) || !(by < 1)) return null;
		const round = (value) => Math.round(value * 1000) / 1000;
		return 'rgba(' + [Math.round(color.r), Math.round(color.g), Math.round(color.b), round(color.a * by)].join(', ') + ')';
	};

	// A group's look: a color, or `{ color, blur }` with a blur radius in pixels.
	const declarations = (look) => {
		const value = typeof look === 'string' ? { color: look, blur: 0 } : look;
		const parts = value.color ? ['background-color: ' + value.color + ' !important'] : [];
		if (value.blur > 0) {
			const filter = 'blur(' + Math.round(value.blur) + 'px)';
			parts.push('-webkit-backdrop-filter: ' + filter + ' !important', 'backdrop-filter: ' + filter + ' !important');
		}
		return parts.join('; ');
	};

	const css = (groups) => ['\#(marker) {}', '@layer arx-transparent-pages {']
		.concat(groups.map(([group, look]) => '[\#(attribute)="' + group + '"] { ' + declarations(look) + '; }'))
		.concat(['}'])
		.join('\n');
	"""#

	/// A plain script, as each document starts: the top-level document only, once.
	public static let documentStartScript: String = #"""
	(() => {
	try {
		if (globalThis.__arxTransparentPages || window.top !== window) return;
		// Sites only: no viewer of WebKit's own, for a PDF, an image or a video.
		if (!/^(https?|file):$/.test(location.protocol)) return;
		if (/^(image|video|audio)\/|^application\/pdf$/.test(document.contentType || '')) return;
	} catch (error) {
		return;
	}
	\#(core)
	const ATTRIBUTE = '\#(attribute)';
	const MAXIMUM_ELEMENTS = 5000;
	const BUTTON_HEIGHT = \#(buttonHeight);
	const SWATCH_SIZE = \#(swatchSize);
	const STRIP_HEIGHT = \#(stripHeight);
	const started = Date.now();
	let sheet = null;
	let text = '';
	let timer = 0;

	const ensureSheet = () => {
		if (!('adoptedStyleSheets' in document)) return null;
		try {
			if (!sheet) sheet = new CSSStyleSheet();
			// A page that sets its own adopted sheets drops ours: it goes back.
			if (!document.adoptedStyleSheets.includes(sheet)) {
				document.adoptedStyleSheets = Array.from(document.adoptedStyleSheets).concat([sheet]);
			}
		} catch (error) {
			return null;
		}
		return sheet;
	};

	// Each element with a background color to scale, and its faint color, read with the sheet off.
	const measure = () => {
		const root = document.documentElement;
		const body = document.body;
		const found = new Map();
		if (!root) return found;
		const elements = [root];
		if (body) elements.push(body);
		if (body) {
			const all = body.getElementsByTagName('*');
			for (let index = 0; index < all.length && elements.length < MAXIMUM_ELEMENTS; index += 1) {
				elements.push(all[index]);
			}
		}
		const matches = (element, selector) => {
			try { return element.matches(selector); } catch (error) { return false; }
		};
		const pixels = (value) => parseFloat(value) || 0;
		const rootStyle = getComputedStyle(root);
		const radius = blurRadius(rootStyle.getPropertyValue('\#(blurProperty)'));
		const hasBackdrop = (style) => {
			const filter = style.backdropFilter || style.webkitBackdropFilter || 'none';
			return filter !== 'none' && filter !== '';
		};
		// Elements come in document order, so a parent is described before its children.
		const holding = new Map();
		const blurring = new Map();
		const declaring = new Map();
		// For a box that paints nothing: how many such boxes up to the nearest one over other
		// content, itself included, while that's no more than the painter depth.
		const reaching = new Map();
		// Each element's computed display, for whether its children are grid or flex items.
		const displays = new Map();
		// The heights measured so far, for whether a box is a segment of a thin strip.
		const heights = new Map();
		const heightOf = (element) => {
			if (!element) return 0;
			if (!heights.has(element)) heights.set(element, element.getBoundingClientRect().height);
			return heights.get(element);
		};
		for (const element of elements) {
			const style = getComputedStyle(element);
			const tag = element.localName;
			const zIndex = parseInt(style.zIndex, 10);
			const declaredText = style.getPropertyValue('\#(factorProperty)').trim();
			declaring.set(element, declaredText);
			displays.set(element, style.display);
			const parentText = declaring.has(element.parentElement)
				? declaring.get(element.parentElement)
				: (element.parentElement ? getComputedStyle(element.parentElement).getPropertyValue('\#(factorProperty)').trim() : '');
			const descriptor = {
				tag,
				role: element.getAttribute('role') || '',
				isRoot: element === root || element === body,
				position: style.position,
				zIndex: Number.isFinite(zIndex) ? zIndex : null,
				inside: holding.get(element.parentElement) === true,
				declared: factorValue(declaredText),
				declaredOwn: declaredText !== '' && declaredText !== parentText,
				manual: style.getPropertyValue('\#(modeProperty)').trim().toLowerCase() === 'manual',
				off: style.getPropertyValue('\#(modeProperty)').trim().toLowerCase() === 'off',
				ownBackdrop: hasBackdrop(style),
				blurred: blurring.get(element.parentElement) === true,
				insideOver: reaching.has(element.parentElement),
				zItem: /\b(flex|grid)\b/.test(displays.has(element.parentElement)
					? displays.get(element.parentElement)
					: (element.parentElement ? getComputedStyle(element.parentElement).display : '')),
				overlay: element.hasAttribute('popover') || element.getAttribute('aria-modal') === 'true' ||
					document.fullscreenElement === element || matches(element, ':modal') || matches(element, ':popover-open'),
			};
			if (style.position === 'fixed') {
				const rect = element.getBoundingClientRect();
				descriptor.across = rect.width >= innerWidth * 0.9;
				descriptor.down = rect.height >= innerHeight * 0.9;
			}
			if (tag === 'a' || tag === 'summary' || tag === 'label') {
				const rounded = [style.borderTopLeftRadius, style.borderTopRightRadius, style.borderBottomLeftRadius, style.borderBottomRightRadius]
					.some((radius) => pixels(radius) > 0);
				const padded = pixels(style.paddingLeft) > 0 || pixels(style.paddingRight) > 0;
				if (rounded && padded) {
					const rect = element.getBoundingClientRect();
					descriptor.button = rect.width > 0 && rect.width < innerWidth / 2 && rect.height <= BUTTON_HEIGHT;
				}
			}
			const parsed = parseColor(style.backgroundColor);
			// Round 7: a small solid shape is content, not a surface: both sides at most
			// SWATCH_SIZE with no elements inside, such as GitHub's language dots (the box as laid out,
			// so a toolbar group around one button isn't one), or a thin strip, its own height or its
			// parent's at most STRIP_HEIGHT, such as GitHub's language bar and its segments.
			if (!descriptor.isRoot && parsed && parsed.a > 0) {
				const rect = element.getBoundingClientRect();
				heights.set(element, rect.height);
				const parentHeight = heightOf(element.parentElement);
				descriptor.swatch = rect.width > 0 && rect.height > 0 &&
					((element.childElementCount === 0 && rect.width <= SWATCH_SIZE && rect.height <= SWATCH_SIZE) ||
						rect.height <= STRIP_HEIGHT ||
						(parentHeight > 0 && parentHeight <= STRIP_HEIGHT));
			}
			holding.set(element, holds(descriptor));
			const by = factor(descriptor);
			const color = scaled(parsed, by);
			const blur = color && radius > 0 && blurs(descriptor, by) ? radius : 0;
			blurring.set(element, descriptor.blurred || descriptor.ownBackdrop || blur > 0);
			if (!descriptor.isRoot && !(parsed && parsed.a > 0) && style.backgroundImage === 'none') {
				let covers = false;
				if (style.position === 'fixed' || style.position === 'absolute') {
					const rect = element.getBoundingClientRect();
					covers = rect.width >= innerWidth * 0.9 && rect.height >= innerHeight * 0.9;
				}
				const reach = isHeader(descriptor) || (sitsOver(descriptor) && !covers)
					? 1
					: (reaching.has(element.parentElement) ? reaching.get(element.parentElement) + 1 : 0);
				if (reach > 0 && reach <= \#(painterDepth)) reaching.set(element, reach);
			}
			if (color) found.set(element, blur > 0 ? { color, blur } : color);
		}
		// A site kept opaque whose root paints nothing: the view draws no background, so the root
		// takes the body's color as the canvas would, or the page's canvas color.
		if (rootStyle.getPropertyValue('\#(modeProperty)').trim().toLowerCase() === 'off') {
			const rootColor = parseColor(rootStyle.backgroundColor);
			if (rootColor && rootColor.a === 0) {
				const bodyColor = body ? parseColor(getComputedStyle(body).backgroundColor) : null;
				found.set(root, bodyColor && bodyColor.a > 0 ? getComputedStyle(body).backgroundColor : 'Canvas');
			}
		}
		return found;
	};

	const run = () => {
		timer = 0;
		const current = ensureSheet();
		if (!current) return;
		current.disabled = true;
		let found = new Map();
		try {
			found = measure();
		} catch (error) {}
		const keyOf = (look) => typeof look === 'string' ? look : look.color + '|' + look.blur;
		const groups = new Map();
		const looks = new Map();
		for (const look of found.values()) {
			const key = keyOf(look);
			if (!groups.has(key)) {
				groups.set(key, String(groups.size));
				looks.set(key, look);
			}
		}
		for (const element of document.querySelectorAll('[' + ATTRIBUTE + ']')) {
			if (!found.has(element)) element.removeAttribute(ATTRIBUTE);
		}
		for (const [element, look] of found) {
			const group = groups.get(keyOf(look));
			if (element.getAttribute(ATTRIBUTE) !== group) element.setAttribute(ATTRIBUTE, group);
		}
		const next = css(Array.from(groups, ([key, group]) => [group, looks.get(key)]));
		if (next !== text) {
			try {
				current.replaceSync(next);
				text = next;
			} catch (error) {}
		}
		current.disabled = false;
	};

	const schedule = (delay) => {
		if (timer) return;
		timer = setTimeout(run, delay);
	};
	const soon = () => schedule(Date.now() - started < 15000 ? 200 : 1000);

	const observer = new MutationObserver(soon);
	const observe = () => {
		if (!document.documentElement) return;
		observer.observe(document.documentElement, {
			childList: true,
			subtree: true,
			attributes: true,
			attributeFilter: ['class', 'style', 'open', 'role', 'aria-modal', 'popover'],
		});
	};
	observe();
	if (!document.documentElement) document.addEventListener('readystatechange', observe, { once: true });
	ensureSheet();
	document.addEventListener('DOMContentLoaded', run, { once: true });
	addEventListener('load', run, { once: true });
	addEventListener('pageshow', run);
	// A popover or dialog opening changes no attribute the observer sees.
	document.addEventListener('toggle', soon, true);
	addEventListener('resize', () => schedule(200));
	try {
		matchMedia('(prefers-color-scheme: dark)').addEventListener('change', run);
	} catch (error) {}
	if (document.body) soon();
	globalThis.__arxTransparentPages = { run };
	})();
	"""#
}
