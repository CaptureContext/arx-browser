import Foundation

/// Transparent pages (DEV-1505): the script that takes a page's own ground away, so the page card
/// behind it lets the window through while the page's content stays.
///
/// Both engines run ``documentStartScript`` in the app's own isolated world of each top-level
/// http(s) or file document as it starts; a PDF, image or media document is left alone. It never touches images, video or anything that isn't a background
/// color or a fully opaque gradient. Once the document has a body it decides, from computed
/// styles and boxes, which elements are the page's ground and which are content surfaces
/// (``core``'s `classify`), marks the ground with ``attribute``, and adopts a constructed sheet
/// that clears a marked element's background in a cascade layer, so it wins over the site's own
/// `!important` rules. It looks again as the document changes, at most every 200 ms for the first
/// 15 seconds and every second after, and as the window resizes or its appearance changes.
///
/// A page whose text wouldn't read over the window's material (dark text in a dark window, light
/// text in a light one) keeps its ground: the page is left exactly as the site draws it.
///
/// The engine has to draw the page with no base color of its own for any of this to show: a
/// Chromium page needs `ArxEngineSetPageTransparentBackground`, a WebKit page `drawsBackground`
/// off.
public enum TransparentPageStyles {
	/// The attribute that marks an element whose background is cleared: `color` clears its
	/// background color, `all` its fully opaque gradient too.
	public static let attribute: String = "data-arx-transparent"

	/// The selector of the sheet's first, empty rule, by which the script finds its sheet again.
	public static let marker: String = "arx-transparent-pages"

	/// The sheet's text: the marker, then the rules for marked elements, in a layer of their own.
	/// An `!important` declaration in a layer wins over any unlayered one, whatever its
	/// specificity; only a site's inline `!important` style still wins.
	public static let css: String = """
	\(marker) {}
	@layer arx-transparent-pages {
		[\(attribute)] { background-color: transparent !important; }
		[\(attribute)="all"] { background-image: none !important; }
	}
	"""

	/// The heuristic, plain functions with no DOM: `parseColor(text)`, `luminance(color)`,
	/// `contrast(a, b)`, `imageKind(text)`, `gradientIsOpaque(text)`, `classify(descriptor,
	/// page)` and `applies(textColor, isDark)`. Tests evaluate it on its own.
	///
	/// `classify` takes what the walker measures of an element: `tag`, `role`, `modal`,
	/// `isRoot` (html or body), `depth` below body, `width` and `height` as fractions of the
	/// viewport, `position`, `zIndex`, `background` (a parsed color or null), `image` (the
	/// computed `background-image`), `radius` and `shadow`; and `page.color`, the page's ground
	/// color once known. It answers `{ action, reason }`, where `action` is `color` or `all` to
	/// clear, `keep` for a content surface, whose inside the walker leaves alone, and `none` for
	/// an element with nothing opaque to clear, which the walker looks into.
	public static let core: String = #"""
	const OPAQUE = 0.95;
	const MEDIA = new Set(['img', 'picture', 'video', 'canvas', 'svg', 'iframe', 'embed', 'object', 'audio']);
	const CONTENT = new Set([
		'pre', 'code', 'kbd', 'samp', 'button', 'input', 'textarea', 'select', 'table', 'thead', 'tbody',
		'tfoot', 'tr', 'td', 'th', 'dialog', 'details', 'summary', 'figure', 'blockquote', 'mark',
	]);
	// The window's material as text reads over it: the see-through page card, light and dark.
	const MATERIAL = { light: { r: 236, g: 236, b: 238, a: 1 }, dark: { r: 30, g: 30, b: 32, a: 1 } };
	const MINIMUM_CONTRAST = 4.5;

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

	const luminance = (color) => {
		const linear = (value) => {
			const unit = value / 255;
			return unit <= 0.03928 ? unit / 12.92 : Math.pow((unit + 0.055) / 1.055, 2.4);
		};
		return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b);
	};

	const contrast = (first, second) => {
		const a = luminance(first);
		const b = luminance(second);
		return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
	};

	// `none`, `gradient` (gradients alone), or `image` for anything with an image in it.
	const imageKind = (text) => {
		if (!text || text === 'none') return 'none';
		if (/url\(|image-set\(|cross-fade\(|element\(|paint\(/i.test(text)) return 'image';
		if (/gradient\(/i.test(text)) return 'gradient';
		return 'image';
	};

	// Whether every color of the gradients is opaque: a subtle, see-through gradient stays.
	const gradientIsOpaque = (text) => {
		const colors = String(text || '').match(/rgba?\([^)]*\)|transparent/gi) || [];
		if (colors.length === 0) return false;
		return colors.every((value) => {
			const color = parseColor(value);
			return !!color && color.a >= OPAQUE;
		});
	};

	const sameColor = (first, second) => !!first && !!second
		&& Math.abs(first.r - second.r) <= 8
		&& Math.abs(first.g - second.g) <= 8
		&& Math.abs(first.b - second.b) <= 8;

	const classify = (descriptor, page) => {
		const tag = String(descriptor.tag || '').toLowerCase();
		if (MEDIA.has(tag)) return { action: 'keep', reason: 'media' };
		const kind = imageKind(descriptor.image);
		if (kind === 'image') return { action: 'keep', reason: 'image' };

		const color = descriptor.background;
		const solidColor = !!color && color.a >= OPAQUE;
		const solidGradient = kind === 'gradient' && gradientIsOpaque(descriptor.image);
		if (!solidColor && !solidGradient) {
			const tinted = (!!color && color.a > 0) || kind === 'gradient';
			return { action: 'none', reason: tinted ? 'translucent' : 'clear' };
		}
		const action = solidGradient ? 'all' : 'color';

		if (descriptor.isRoot) return { action, reason: 'root' };
		if (CONTENT.has(tag)) return { action: 'keep', reason: 'content' };
		const role = String(descriptor.role || '').toLowerCase();
		if (descriptor.modal || role === 'dialog' || role === 'alertdialog') return { action: 'keep', reason: 'dialog' };
		if (descriptor.position === 'fixed' || descriptor.position === 'sticky') {
			// A layer behind everything that only paints the page's ground.
			const behind = descriptor.zIndex === null || descriptor.zIndex === undefined || descriptor.zIndex <= 0;
			if (descriptor.width >= 0.98 && descriptor.height >= 0.98 && behind) return { action, reason: 'backdrop' };
			return { action: 'keep', reason: 'floating' };
		}
		if (descriptor.radius > 0 || descriptor.shadow) return { action: 'keep', reason: 'card' };
		if (descriptor.width < 0.9) return { action: 'keep', reason: 'narrow' };
		if (page && page.color) {
			return solidColor && sameColor(color, page.color)
				? { action, reason: 'page' }
				: { action: 'keep', reason: 'band' };
		}
		if (descriptor.height >= 0.6 && descriptor.depth <= 4) return { action, reason: 'container' };
		return { action: 'keep', reason: 'band' };
	};

	// Whether the page's text reads over the window's material.
	const applies = (textColor, isDark) => {
		if (!textColor || textColor.a < 0.5) return false;
		return contrast(textColor, isDark ? MATERIAL.dark : MATERIAL.light) >= MINIMUM_CONTRAST;
	};
	"""#

	/// A plain script, as each document starts: the top-level document only, once.
	public static let documentStartScript: String = #"""
	(() => {
	try {
		if (globalThis.__arxTransparentPages || window.top !== window) return;
		// Sites only: no viewer of Chromium's own, for a PDF, an image or a video.
		if (!/^(https?|file):$/.test(location.protocol)) return;
		if (/^(image|video|audio)\/|^application\/pdf$/.test(document.contentType || '')) return;
	} catch (error) {
		return;
	}
	\#(core)
	const ATTRIBUTE = '\#(attribute)';
	const MARKER = '\#(marker)';
	const CSS = \#(cssLiteral);
	const MAXIMUM_ELEMENTS = 400;
	const MAXIMUM_DEPTH = 6;
	const started = Date.now();
	let sheet = null;
	let timer = 0;

	const ensureSheet = () => {
		if (!('adoptedStyleSheets' in document)) return null;
		try {
			if (!sheet) {
				sheet = new CSSStyleSheet();
				sheet.replaceSync(CSS);
			}
			// A page that sets its own adopted sheets drops ours: it goes back.
			if (!document.adoptedStyleSheets.includes(sheet)) {
				document.adoptedStyleSheets = Array.from(document.adoptedStyleSheets).concat([sheet]);
			}
		} catch (error) {
			return null;
		}
		return sheet;
	};

	const opaqueColor = (element) => {
		if (!element) return null;
		const color = parseColor(getComputedStyle(element).backgroundColor);
		return color && color.a >= OPAQUE ? color : null;
	};

	const describe = (element, depth, width, height) => {
		const style = getComputedStyle(element);
		const box = element.getBoundingClientRect();
		const zIndex = parseInt(style.zIndex, 10);
		return {
			tag: element.localName,
			role: element.getAttribute('role') || '',
			modal: element.getAttribute('aria-modal') === 'true',
			isRoot: element === document.documentElement || element === document.body,
			depth,
			width: width ? box.width / width : 0,
			height: height ? box.height / height : 0,
			position: style.position,
			zIndex: Number.isFinite(zIndex) ? zIndex : null,
			background: parseColor(style.backgroundColor),
			image: style.backgroundImage,
			radius: parseFloat(style.borderTopLeftRadius) || 0,
			shadow: !!style.boxShadow && style.boxShadow !== 'none',
		};
	};

	// What to clear: each element and `color` or `all`. Reads the page as the site draws it.
	const decide = () => {
		const root = document.documentElement;
		const body = document.body;
		const decisions = new Map();
		if (!root || !body) return { decisions, applies: false };

		const width = innerWidth;
		const height = innerHeight;
		const page = { color: opaqueColor(root) || opaqueColor(body) };
		const isDark = matchMedia('(prefers-color-scheme: dark)').matches;
		const reads = applies(parseColor(getComputedStyle(body).color), isDark);
		if (!reads) return { decisions, applies: false };

		for (const element of [root, body]) {
			const decision = classify(describe(element, 0, width, height), page);
			if (decision.action === 'color' || decision.action === 'all') decisions.set(element, decision.action);
		}
		const queue = Array.from(body.children).map((element) => [element, 1]);
		let visited = 0;
		while (queue.length > 0 && visited < MAXIMUM_ELEMENTS) {
			const [element, depth] = queue.shift();
			visited += 1;
			const decision = classify(describe(element, depth, width, height), page);
			if (decision.action === 'keep') continue;
			if (decision.action !== 'none') {
				decisions.set(element, decision.action);
				if (!page.color) page.color = opaqueColor(element);
			}
			if (depth >= MAXIMUM_DEPTH) continue;
			for (const child of element.children) queue.push([child, depth + 1]);
		}
		return { decisions, applies: true };
	};

	const run = () => {
		timer = 0;
		const current = ensureSheet();
		if (!current) return;
		current.disabled = true;
		let result;
		try {
			result = decide();
		} catch (error) {
			result = { decisions: new Map(), applies: false };
		}
		for (const element of document.querySelectorAll('[' + ATTRIBUTE + ']')) {
			if (!result.decisions.has(element)) element.removeAttribute(ATTRIBUTE);
		}
		for (const [element, action] of result.decisions) {
			if (element.getAttribute(ATTRIBUTE) !== action) element.setAttribute(ATTRIBUTE, action);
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

	/// ``css`` as a JavaScript string literal.
	private static var cssLiteral: String {
		let data = (try? JSONSerialization.data(withJSONObject: [css], options: [])) ?? Data("[\"\"]".utf8)
		return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
	}
}
