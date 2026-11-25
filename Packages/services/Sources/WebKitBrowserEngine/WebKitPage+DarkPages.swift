import AppKit
import BrowserCore
import WebKit

// MARK: - Dark pages (DEV-1369)

/// Dark pages on a WebKit page. Chromium darkens pages in its renderer (DEV-1020); WebKit has no
/// such switch, so Arx darkens a WebKit page with a stylesheet of its own, from a script in Arx's
/// own world that the page can't see or change. The page's sites follow the same configuration
/// as Chromium's pages: whether dark pages are on, and each profile's sites they stay off on.
///
/// The stylesheet inverts the page's colors and turns its hues back, then inverts images, video,
/// canvases and frames again so they keep their own colors. A page with a dark look of its own
/// (its `color-scheme` includes dark, or its background is already dark) is left as it is. While
/// the page is darkened its view is dark, so a site's `prefers-color-scheme: dark` rules apply.
///
/// A document starts dark: the script runs at document start once the response for a darkened
/// site arrives, and as each document commits the page checks the site again. A change restyles
/// the open document without reloading it.
@MainActor
internal final class WebKitPageDarkening {
	/// Whether the page at an address is darkened; nil while dark pages are off.
	internal var darkens: (@MainActor (URL) -> Bool)?

	/// The document-start script in the page's user scripts, while new documents start dark.
	internal var userScript: WKUserScript?

	/// Whether the open document was last told to be dark.
	internal var isApplied: Bool = false
}

extension WebKitPage {
	/// Whether the page at `url` is darkened now.
	internal func darkens(_ url: URL?) -> Bool {
		guard let url, let darkens = darkening.darkens else { return false }

		return darkens(url)
	}

	/// The next document, from `url`, starts dark or light.
	internal func prepareDarkPages(for url: URL?) {
		setDarkPagesUserScript(darkens(url))
	}

	/// The open document and the next ones follow the current configuration.
	internal func applyDarkPages() {
		let isDark = darkens(webView.url)
		setDarkPagesUserScript(isDark)
		webView.appearance = isDark ? NSAppearance(named: .darkAqua) : nil
		guard isDark || darkening.isApplied else { return }

		darkening.isApplied = isDark
		let webView = webView
		Task { @MainActor in
			_ = try? await webView.callAsyncJavaScript(
				WebKitDarkPagesScript.source(isDark: isDark),
				arguments: [:],
				in: nil,
				contentWorld: WebKitPage.scriptWorld
			)
		}
	}

	/// Whether the open document has Arx's dark stylesheet, as the page reports it.
	internal func showsDarkPageStylesheet() async -> Bool {
		let outcome = try? await evaluate(
			"return window.__arxDarkPages ? window.__arxDarkPages.isApplied() : false;",
			in: Self.scriptWorld,
			maximumBytes: 16,
			timeout: .seconds(2)
		)
		return outcome == .value("true")
	}

	/// Puts the document-start script in the page's user scripts, or takes it out. WebKit can't
	/// remove one user script, so the others are put back as they were.
	private func setDarkPagesUserScript(_ isDark: Bool) {
		guard isDark != (darkening.userScript != nil) else { return }

		let controller = webView.configuration.userContentController
		if isDark {
			let script = WebKitDarkPagesScript.userScript()
			controller.addUserScript(script)
			darkening.userScript = script
		} else {
			let others = controller.userScripts.filter { $0 !== darkening.userScript }
			controller.removeAllUserScripts()
			for script in others {
				controller.addUserScript(script)
			}
			darkening.userScript = nil
		}
	}
}

/// The dark pages script: it keeps one stylesheet per document in Arx's world and adopts it into
/// the document while the page is dark and has no dark look of its own.
internal enum WebKitDarkPagesScript {
	/// The stylesheet. The root's background is white only where the page gives it none, so a page
	/// with a transparent root darkens too; zero-specificity selectors leave the page's own rules
	/// in charge of everything but the filters.
	internal static let stylesheet: String = """
	:root {
		filter: invert(0.92) hue-rotate(180deg) !important;
		color-scheme: only light !important;
	}
	:where(:root) { background-color: #fff; }
	img, picture, video, canvas, iframe, embed, object, svg image {
		filter: invert(1) hue-rotate(180deg) !important;
	}
	"""

	@MainActor
	internal static func userScript() -> WKUserScript {
		WKUserScript(
			source: "(() => {\n\(source(isDark: true))\n})();",
			injectionTime: .atDocumentStart,
			forMainFrameOnly: true,
			in: WebKitPage.scriptWorld
		)
	}

	/// Darkens the document or restores it, and returns whether the stylesheet is applied.
	internal static func source(isDark: Bool) -> String {
		"""
		const pages = window.__arxDarkPages || (window.__arxDarkPages = (() => {
			const sheet = new CSSStyleSheet();
			sheet.replaceSync(\(javaScriptString(stylesheet)));
			let isOn = false;
			let ownDark = false;
			const adopted = () => document.adoptedStyleSheets.includes(sheet);
			const adopt = (value) => {
				if (value === adopted()) return;
				document.adoptedStyleSheets = value
					? [...document.adoptedStyleSheets, sheet]
					: document.adoptedStyleSheets.filter((each) => each !== sheet);
			};
			const isDarkColor = (color) => {
				const parts = (color.match(/[\\d.]+/g) || []).map(Number);
				if (parts.length < 3 || (parts.length > 3 && parts[3] === 0)) return null;
				const [r, g, b] = parts;
				return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 < 0.4;
			};
			const hasOwnDarkLook = () => {
				const root = document.documentElement;
				if (!root) return false;
				const meta = document.querySelector('meta[name="color-scheme"]');
				if (meta && /\\bdark\\b/.test(meta.content) && !/\\blight\\b/.test(meta.content)) return true;
				const wasAdopted = adopted();
				adopt(false);
				const scheme = getComputedStyle(root).colorScheme || '';
				const body = document.body;
				const backgrounds = [body && getComputedStyle(body).backgroundColor, getComputedStyle(root).backgroundColor];
				adopt(wasAdopted);
				if (/\\bdark\\b/.test(scheme) && !/\\blight\\b/.test(scheme)) return true;
				for (const color of backgrounds) {
					if (!color) continue;
					const dark = isDarkColor(color);
					if (dark !== null) return dark;
				}
				return false;
			};
			const update = () => {
				ownDark = isOn && document.readyState !== 'loading' ? hasOwnDarkLook() : false;
				adopt(isOn && !ownDark);
			};
			document.addEventListener('DOMContentLoaded', update);
			window.addEventListener('load', update);
			matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => setTimeout(update, 0));
			return {
				set(value) { isOn = value; update(); return adopted(); },
				isApplied: adopted,
			};
		})());
		return pages.set(\(isDark));
		"""
	}

	private static func javaScriptString(_ text: String) -> String {
		let data = try? JSONSerialization.data(withJSONObject: [text])
		let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
		return String(array.dropFirst().dropLast())
	}
}
