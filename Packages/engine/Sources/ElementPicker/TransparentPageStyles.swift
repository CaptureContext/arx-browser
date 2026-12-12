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

	/// The heuristic, plain functions with no DOM: `parseColor(text)`, `factor(descriptor)`,
	/// `scaled(color, factor)` and `css(groups)`. Tests evaluate it on its own.
	///
	/// `factor` takes `tag`, `role`, `isRoot` (html or body) and `position`, and answers the
	/// factor for its background. `scaled` multiplies a parsed color's alpha, so a color that's
	/// already see-through gets fainter by the same factor, and answers null for one with nothing
	/// to scale. `css` writes the sheet for `[[group, rgba], …]`.
	public static let core: String = #"""
	const ROOT_FACTOR = \#(rootFactor);
	const HEADER_FACTOR = \#(headerFactor);
	const OTHER_FACTOR = \#(otherFactor);
	const HEADERS = new Set(['header', 'nav']);
	const HEADER_ROLES = new Set(['banner', 'navigation']);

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

	const factor = (descriptor) => {
		if (descriptor.isRoot) return ROOT_FACTOR;
		if (descriptor.position === 'fixed' || descriptor.position === 'sticky') return HEADER_FACTOR;
		if (HEADERS.has(String(descriptor.tag || '').toLowerCase())) return HEADER_FACTOR;
		if (HEADER_ROLES.has(String(descriptor.role || '').toLowerCase())) return HEADER_FACTOR;
		return OTHER_FACTOR;
	};

	const scaled = (color, by) => {
		if (!color || !(color.a > 0) || !(by < 1)) return null;
		const round = (value) => Math.round(value * 1000) / 1000;
		return 'rgba(' + [Math.round(color.r), Math.round(color.g), Math.round(color.b), round(color.a * by)].join(', ') + ')';
	};

	const css = (groups) => ['\#(marker) {}', '@layer arx-transparent-pages {']
		.concat(groups.map(([group, color]) => '[\#(attribute)="' + group + '"] { background-color: ' + color + ' !important; }'))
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
		for (const element of elements) {
			const style = getComputedStyle(element);
			const color = scaled(parseColor(style.backgroundColor), factor({
				tag: element.localName,
				role: element.getAttribute('role') || '',
				isRoot: element === root || element === body,
				position: style.position,
			}));
			if (color) found.set(element, color);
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
		const groups = new Map();
		for (const color of found.values()) {
			if (!groups.has(color)) groups.set(color, String(groups.size));
		}
		for (const element of document.querySelectorAll('[' + ATTRIBUTE + ']')) {
			if (!found.has(element)) element.removeAttribute(ATTRIBUTE);
		}
		for (const [element, color] of found) {
			const group = groups.get(color);
			if (element.getAttribute(ATTRIBUTE) !== group) element.setAttribute(ATTRIBUTE, group);
		}
		const next = css(Array.from(groups, ([color, group]) => [group, color]));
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
			attributeFilter: ['class', 'style'],
		});
	};
	observe();
	if (!document.documentElement) document.addEventListener('readystatechange', observe, { once: true });
	ensureSheet();
	document.addEventListener('DOMContentLoaded', run, { once: true });
	addEventListener('load', run, { once: true });
	addEventListener('pageshow', run);
	addEventListener('resize', () => schedule(200));
	try {
		matchMedia('(prefers-color-scheme: dark)').addEventListener('change', run);
	} catch (error) {}
	if (document.body) soon();
	globalThis.__arxTransparentPages = { run };
	})();
	"""#
}
