import AppKit
import BrowserCore
import BrowserEngineClient
import WebKit

// MARK: - Dark pages (DEV-1369, DEV-1562)

/// Page tones on a WebKit page. Chromium tones pages in its renderer (DEV-1020); WebKit has no
/// such switch Arx may use, so Arx tones a WebKit page with a stylesheet of its own, from a script
/// in Arx's own world that the page can't see or change. The page's sites follow the same
/// configuration as Chromium's pages: the default tone, and each profile's sites with another.
///
/// The stylesheet inverts the page's colors and turns its hues back, then inverts images, video,
/// canvases and frames again so they keep their own colors. Inverting darkens a light page and
/// lightens a dark one, so one stylesheet serves both tones. The script measures how the page
/// draws itself (``PageToneScript``) and leaves a page already in its tone alone (DEV-1562): a
/// dark page under Dark, a light one under Light. It measures again when the document finishes
/// loading and whenever the page's root, body or head change, so a theme a script applies late
/// is seen, and a page whose ground is mixed keeps its last answer instead of flipping.
///
/// While a page's tone is Dark its view is dark, so a site's `prefers-color-scheme: dark` rules
/// apply, and while it's Light its view is light.
///
/// A document under Dark starts darkened: the script runs at document start once the response
/// for such a site arrives, and as each document commits the page checks the site again. A
/// change restyles the open document without reloading it.
@MainActor
internal final class WebKitPageDarkening {
	/// The tone of the page at an address; nil while no page of its profile has one.
	internal var tone: (@MainActor (URL) -> PageTone)?

	/// The document-start script in the page's user scripts, and the tone new documents start
	/// with.
	internal var userScript: (script: WKUserScript, tone: PageTone)?

	/// The tone the open document was last told.
	internal var applied: PageTone = .original
}

extension WebKitPage {
	/// The tone of the page at `url` now.
	internal func tone(_ url: URL?) -> PageTone {
		guard let url, let tone = darkening.tone else { return .original }

		return tone(url)
	}

	/// The next document, from `url`, starts with its site's tone.
	internal func prepareDarkPages(for url: URL?) {
		setDarkPagesUserScript(tone(url))
	}

	/// The open document and the next ones follow the current configuration.
	internal func applyDarkPages() {
		let tone = tone(webView.url)
		setDarkPagesUserScript(tone)
		webView.appearance = switch tone {
		case .original: nil
		case .dark: NSAppearance(named: .darkAqua)
		case .light: NSAppearance(named: .aqua)
		}
		guard tone != .original || darkening.applied != .original else { return }

		darkening.applied = tone
		let webView = webView
		Task { @MainActor in
			_ = try? await webView.callAsyncJavaScript(
				WebKitDarkPagesScript.source(tone: tone),
				arguments: [:],
				in: nil,
				contentWorld: WebKitPage.scriptWorld
			)
		}
	}

	/// Whether the open document has Arx's stylesheet, as the page reports it.
	internal func showsDarkPageStylesheet() async -> Bool {
		let outcome = try? await evaluate(
			"return window.__arxDarkPages ? window.__arxDarkPages.isApplied() : false;",
			in: Self.scriptWorld,
			maximumBytes: 16,
			timeout: .seconds(2)
		)
		return outcome == .value("true")
	}

	/// How the open document draws itself, as the page last measured it; nil before it has.
	internal func drawnTone() async -> DrawnTone? {
		let outcome = try? await evaluate(
			"return window.__arxDarkPages ? window.__arxDarkPages.drawn() : null;",
			in: Self.scriptWorld,
			maximumBytes: 16,
			timeout: .seconds(2)
		)
		guard case let .value(text) = outcome else { return nil }

		return DrawnTone(rawValue: text.trimmingCharacters(in: .init(charactersIn: "\"")))
	}

	/// Puts the document-start script for `tone` in the page's user scripts, or takes it out.
	/// WebKit can't remove one user script, so the others are put back as they were.
	private func setDarkPagesUserScript(_ tone: PageTone) {
		guard tone != (darkening.userScript?.tone ?? .original) else { return }

		let controller = webView.configuration.userContentController
		if let current = darkening.userScript?.script {
			let others = controller.userScripts.filter { $0 !== current }
			controller.removeAllUserScripts()
			for script in others {
				controller.addUserScript(script)
			}
			darkening.userScript = nil
		}
		guard tone != .original else { return }

		let script = WebKitDarkPagesScript.userScript(tone: tone)
		controller.addUserScript(script)
		darkening.userScript = (script, tone)
	}
}

/// The page tones script: it keeps one stylesheet per document in Arx's world and adopts it into
/// the document while the page's tone isn't the one it draws itself in.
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
	internal static func userScript(tone: PageTone) -> WKUserScript {
		WKUserScript(
			source: "(() => {\n\(source(tone: tone))\n})();",
			injectionTime: .atDocumentStart,
			forMainFrameOnly: true,
			in: WebKitPage.scriptWorld
		)
	}

	/// Gives the document its tone, and returns whether the stylesheet is applied.
	///
	/// The stylesheet comes off while the script measures, in one turn with nothing painted
	/// between: its `color-scheme` and root background would otherwise be what gets measured.
	/// The measurement settles as ``DrawnToneTracker`` does.
	internal static func source(tone: PageTone) -> String {
		"""
		const pages = window.__arxDarkPages || (window.__arxDarkPages = (() => {
			const sheet = new CSSStyleSheet();
			sheet.replaceSync(\(javaScriptString(stylesheet)));
			const measure = \(PageToneScript.measure);
			const settles = \(DrawnToneTracker.settles);
			let tone = 'original';
			let drawn = null;
			let pending = 0;
			const adopted = () => document.adoptedStyleSheets.includes(sheet);
			const adopt = (value) => {
				if (value === adopted()) return;
				document.adoptedStyleSheets = value
					? [...document.adoptedStyleSheets, sheet]
					: document.adoptedStyleSheets.filter((each) => each !== sheet);
			};
			const update = () => {
				if (tone === 'original') { adopt(false); return; }
				if (document.body) {
					const wasAdopted = adopted();
					adopt(false);
					let reading = null;
					try { reading = measure(); } catch (error) {}
					adopt(wasAdopted);
					if (reading && reading.dark >= settles && reading.dark >= reading.light) drawn = 'dark';
					else if (reading && reading.light >= settles) drawn = 'light';
				}
				adopt(tone === 'dark' ? drawn !== 'dark' : drawn === 'dark');
			};
			const later = () => {
				clearTimeout(pending);
				pending = setTimeout(update, 120);
			};
			const watch = () => {
				const observer = new MutationObserver(later);
				observer.observe(document.documentElement, { attributes: true });
				if (document.body) observer.observe(document.body, { attributes: true });
				if (document.head) observer.observe(document.head, { childList: true });
			};
			document.addEventListener('DOMContentLoaded', () => { watch(); update(); });
			window.addEventListener('load', update);
			if (document.readyState !== 'loading') watch();
			matchMedia('(prefers-color-scheme: dark)').addEventListener('change', later);
			return {
				set(value) { tone = value; update(); return adopted(); },
				isApplied: adopted,
				drawn: () => drawn,
			};
		})());
		return pages.set(\(javaScriptString(tone.rawValue)));
		"""
	}

	private static func javaScriptString(_ text: String) -> String {
		let data = try? JSONSerialization.data(withJSONObject: [text])
		let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
		return String(array.dropFirst().dropLast())
	}
}
