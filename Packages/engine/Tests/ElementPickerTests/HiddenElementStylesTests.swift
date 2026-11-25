import AppKit
import Foundation
import Testing
import WebKit

@testable import ElementPicker

/// DEV-1019: the stylesheet that keeps a profile's hidden elements hidden, the same on both
/// engines. Its scripts run here in WebKit's client world, an isolated world as both engines'
/// are, on pages loaded offscreen.
@MainActor
@Suite
internal struct HiddenElementStylesTests {
	@Test
	internal func linesGroupBySiteKeepingOnlyPlainSelectorsOnce() {
		let sites = HiddenElementStyles.sites(from: [
			"Example.com##.ad",
			"example.com##.ad",
			"example.com##div.banner",
			"news.example##+js(noop)",
			"news.example##aside:remove()",
			"no-separator",
			"##.orphan",
			"[::1]##main > p",
		])
		#expect(sites == [
			"example.com": [".ad", "div.banner"],
			"[::1]": ["main > p"],
		])
	}

	@Test
	internal func aHostGetsItsOwnLinesAndItsParentDomains() {
		let sites = [
			"example.com": [".ad"],
			"www.example.com": ["#promo", ".ad"],
			"com": [".everywhere"],
			"other.example": [".no"],
			"[::1]": ["p"],
		]
		#expect(HiddenElementStyles.selectors(for: "WWW.example.com", in: sites) == ["#promo", ".ad", ".everywhere"])
		#expect(HiddenElementStyles.selectors(for: "example.com", in: sites) == [".ad", ".everywhere"])
		#expect(HiddenElementStyles.selectors(for: "[::1]", in: sites) == ["p"])
		#expect(HiddenElementStyles.selectors(for: "localhost", in: sites) == [])
		#expect(HiddenElementStyles.css([".ad"]) == "arx-hidden-elements {}\n.ad { display: none !important; }")
	}

	private static let page: String = """
	<!doctype html>
	<html><head><meta http-equiv="Content-Security-Policy" content="default-src 'none'"></head><body>
	<div class="ad">Ad</div>
	<div id="promo">Promo</div>
	<p class="keep">Keep</p>
	<iframe id="frame" srcdoc="<aside class='ad'>Framed ad</aside>"></iframe>
	</body></html>
	"""

	@Test
	internal func theDocumentStartScriptHidesOnAPageThatAllowsNoStyles() async throws {
		let sites = ["example.com": [".ad"], "www.example.com": ["#promo"], "other.example": [".keep"]]
		let page = try await Page(html: Self.page, documentStart: HiddenElementStyles.documentStartScript(sites: sites))
		let display: [String] = try await page.run("""
		return ['.ad', '#promo', '.keep'].map((selector) => getComputedStyle(document.querySelector(selector)).display);
		""")
		#expect(display == ["none", "none", "block"])

		// The srcdoc frame has no host of its own: it takes its parent's.
		try await page.waitFor("""
		const inner = document.getElementById('frame').contentDocument.querySelector('.ad');
		return inner !== null && getComputedStyle(inner).display === 'none';
		""")
	}

	@Test
	internal func theUpdateScriptAddsAndTakesOutRulesOnAPageAlreadyOpen() async throws {
		let page = try await Page(html: Self.page)
		let shown: String = try await page.run("return getComputedStyle(document.querySelector('.ad')).display;")
		#expect(shown == "block")

		let count: Int = try await page.run(HiddenElementStyles.updateScript(sites: ["example.com": [".ad", ".keep"]]))
		#expect(count == 2)
		let hidden: [String] = try await page.run("""
		const inner = document.getElementById('frame').contentDocument.querySelector('.ad');
		return [document.querySelector('.ad'), document.querySelector('.keep'), inner].map((element) => getComputedStyle(element).display);
		""")
		#expect(hidden == ["none", "none", "none"])

		let after: Int = try await page.run(HiddenElementStyles.updateScript(sites: ["example.com": [".keep"]]))
		#expect(after == 1)
		let ad: String = try await page.run("return getComputedStyle(document.querySelector('.ad')).display;")
		#expect(ad == "block")

		// No lines left: the sheet goes, and nothing else of the page's sheets.
		let none: Int = try await page.run(HiddenElementStyles.updateScript(sites: [:]))
		#expect(none == 0)
		let sheets: Int = try await page.run("return document.adoptedStyleSheets.length;")
		#expect(sheets == 0)
	}

	@Test
	internal func showingAnElementAgainTakesItsRuleOutOfTheSheet() async throws {
		let page = try await Page(
			html: Self.page,
			documentStart: HiddenElementStyles.documentStartScript(sites: ["example.com": ["div.ad", "#promo"]])
		)
		let opened: ElementPicker.Event = try await page.run(ElementPicker.open(style: ElementPickerTests.style(keepsOpen: true)))
		let session = try #require(opened.session)
		let event: ElementPicker.Event = try await page.run(ElementPicker.poll(session: session, commands: [.unhide("div.ad")]))
		#expect(event.shown == ["div.ad": true])
		let display: [String] = try await page.run("""
		return ['.ad', '#promo'].map((selector) => getComputedStyle(document.querySelector(selector)).display);
		""")
		#expect(display == ["block", "none"])
	}

	/// A page at `https://www.example.com/` loaded offscreen, with `documentStart` run in the
	/// client world as each of its documents starts, in every frame.
	@MainActor
	private final class Page {
		let view: WKWebView
		let window: NSWindow

		init(
			html: String,
			documentStart: String? = nil
		) async throws {
			let configuration = WKWebViewConfiguration()
			configuration.websiteDataStore = .nonPersistent()
			if let documentStart {
				configuration.userContentController.addUserScript(WKUserScript(
					source: documentStart,
					injectionTime: .atDocumentStart,
					forMainFrameOnly: false,
					in: .defaultClient
				))
			}
			view = WKWebView(frame: .init(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
			window = NSWindow(
				contentRect: .init(x: -10_000, y: -10_000, width: 640, height: 480),
				styleMask: [.borderless],
				backing: .buffered,
				defer: false
			)
			window.isReleasedWhenClosed = false
			window.contentView = view
			view.loadHTMLString(html, baseURL: URL(string: "https://www.example.com/"))
			for _ in 0 ..< 100 where view.isLoading {
				try await Task.sleep(for: .milliseconds(50))
			}
		}

		func run<Value: Decodable>(_ script: String) async throws -> Value {
			let wrapped = "const value = await (async () => {\n\(script)\n})();\nreturn JSON.stringify(value);"
			let result = try await view.callAsyncJavaScript(wrapped, contentWorld: .defaultClient)
			let json = try #require(result as? String)
			return try JSONDecoder().decode(Value.self, from: Data(json.utf8))
		}

		func waitFor(_ script: String) async throws {
			for _ in 0 ..< 60 {
				let done: Bool = try await run(script)
				if done { return }
				try await Task.sleep(for: .milliseconds(50))
			}
			Issue.record("never: \(script)")
		}
	}
}
