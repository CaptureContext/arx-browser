import BrowserCore
import Foundation

/// Measures how a page draws itself (DEV-1562), so Dark leaves an already dark site alone and
/// Light an already light one. One script for both engines: a WebKit page runs it from Arx's
/// dark pages script, a Chromium page when the app asks.
///
/// It reads the page's own styles, which neither engine's darkening changes (Blink recolors as
/// it paints, and Arx's WebKit stylesheet is a filter), so a measurement never sees its own
/// result. What it measures is the ground: the areas the page's big boxes paint over the whole
/// document, up to six screens of it, and not only the part in view, so a dark banner on a
/// light site doesn't make the site dark. A box deep in the page counts when it's large; a
/// picture, a video or a frame is neither dark nor light. Where nothing paints, the ground is
/// the canvas: white, or dark for a page whose `color-scheme`, by its style or its meta tag, is
/// dark.
public enum PageToneScript {
	/// A JavaScript expression: a function that returns `{dark, light}`, the shares of the
	/// ground drawn dark and drawn light, or null for a document with nothing to measure yet.
	public static let measure: String = """
	(() => {
		const root = document.documentElement;
		const body = document.body;
		if (!root || !body) return null;
		const viewWidth = Math.max(root.clientWidth, window.innerWidth || 0);
		const viewHeight = window.innerHeight || root.clientHeight;
		if (!viewWidth || !viewHeight) return null;
		const width = Math.max(root.scrollWidth, viewWidth);
		const height = Math.min(Math.max(root.scrollHeight, body.scrollHeight, viewHeight), viewHeight * 6);
		const channels = (text) => (text.match(/-?[\\d.]+(?:e-?\\d+)?%?/g) || []).map((part) =>
			part.endsWith('%') ? parseFloat(part) / 100 : parseFloat(part));
		const parse = (color) => {
			if (!color) return null;
			if (color.startsWith('rgb')) {
				const parts = channels(color);
				if (parts.length < 3) return null;
				return { r: parts[0] / 255, g: parts[1] / 255, b: parts[2] / 255, a: parts.length > 3 ? parts[3] : 1 };
			}
			const space = color.match(/^color\\((srgb|srgb-linear|display-p3)\\s+(.*)\\)$/);
			if (space) {
				const parts = channels(space[2]);
				if (parts.length < 3) return null;
				return { r: parts[0], g: parts[1], b: parts[2], a: parts.length > 3 ? parts[3] : 1, linear: space[1] === 'srgb-linear' };
			}
			return null;
		};
		const lightness = (color) => {
			const linear = (value) => color.linear ? value : value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
			const y = 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b);
			return y > 0.008856 ? 116 * Math.cbrt(y) - 16 : 903.3 * y;
		};
		const tone = (value) => value < 40 ? 'dark' : value > 65 ? 'light' : 'middle';
		const painted = (style) => {
			const color = parse(style.backgroundColor);
			if (color && color.a >= 0.5) return tone(lightness(color));
			const image = style.backgroundImage;
			if (!image || image === 'none') return null;
			if (!image.includes('gradient(') || image.includes('url(')) return 'picture';
			const stops = (image.match(/rgba?\\([^)]*\\)|color\\([^)]*\\)/g) || []).map(parse).filter((stop) => stop && stop.a >= 0.5);
			if (!stops.length) return null;
			return tone(stops.reduce((sum, stop) => sum + lightness(stop), 0) / stops.length);
		};
		const rootStyle = getComputedStyle(root);
		const meta = document.querySelector('meta[name="color-scheme"]');
		const scheme = (rootStyle.colorScheme || '') + ' ' + ((meta && meta.content) || '');
		const darkCanvas = /\\bdark\\b/.test(scheme)
			&& (!/\\blight\\b/.test(scheme) || matchMedia('(prefers-color-scheme: dark)').matches);
		const canvas = painted(rootStyle) || painted(getComputedStyle(body)) || (darkCanvas ? 'dark' : 'light');
		const least = viewWidth * viewHeight * 0.08;
		const boxes = [];
		const media = new Set(['IMG', 'PICTURE', 'VIDEO', 'CANVAS', 'IFRAME', 'EMBED', 'OBJECT', 'SVG']);
		const stack = [[body, 0]];
		let visited = 0;
		while (stack.length && visited < 800) {
			const [element, depth] = stack.pop();
			visited += 1;
			if (element !== body) {
				const rect = element.getBoundingClientRect();
				if (rect.width * rect.height < least) continue;
				const style = getComputedStyle(element);
				if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity) < 0.5 || style.position === 'fixed') continue;
				const kind = media.has(element.tagName.toUpperCase()) ? 'picture' : painted(style);
				if (kind) {
					boxes.push({
						left: rect.left + window.scrollX, top: rect.top + window.scrollY,
						right: rect.right + window.scrollX, bottom: rect.bottom + window.scrollY, kind,
					});
				}
				if (media.has(element.tagName.toUpperCase())) continue;
			}
			if (depth >= 10) continue;
			for (let index = element.children.length - 1; index >= 0; index -= 1) stack.push([element.children[index], depth + 1]);
		}
		const columns = 6;
		const rows = Math.max(6, Math.min(36, Math.round(height / viewHeight * 6)));
		const counts = { dark: 0, light: 0, middle: 0, picture: 0 };
		for (let row = 0; row < rows; row += 1) {
			for (let column = 0; column < columns; column += 1) {
				const x = (column + 0.5) * width / columns;
				const y = (row + 0.5) * height / rows;
				let kind = canvas;
				for (const box of boxes) {
					if (x >= box.left && x < box.right && y >= box.top && y < box.bottom) kind = box.kind;
				}
				counts[kind] += 1;
			}
		}
		const total = rows * columns;
		return { dark: counts.dark / total, light: counts.light / total };
	})
	"""

	/// The reading in a measurement's JSON, nil for null or anything that isn't one.
	public static func reading(json: String) -> DrawnToneReading? {
		guard
			let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
			let dark = (object["dark"] as? NSNumber)?.doubleValue,
			let light = (object["light"] as? NSNumber)?.doubleValue,
			dark.isFinite, light.isFinite
		else { return nil }

		return .init(dark: min(max(dark, 0), 1), light: min(max(light, 0), 1))
	}
}
