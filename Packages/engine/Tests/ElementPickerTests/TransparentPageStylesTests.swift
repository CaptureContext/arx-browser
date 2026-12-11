import Foundation
import AppKit
import JavaScriptCore
import Testing
import WebKit

@testable import ElementPicker

/// DEV-1505: the heuristic that tells a page's ground from its content surfaces, run as the page
/// runs it, in JavaScriptCore.
@Suite
internal struct TransparentPageStylesTests {
	private let context: JSContext

	internal init() throws {
		let context = try #require(JSContext())
		context.evaluateScript(TransparentPageStyles.core + "\nglobalThis.__core = { parseColor, luminance, contrast, imageKind, gradientIsOpaque, classify, applies };")
		#expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
		self.context = context
	}

	// MARK: - Colors

	@Test
	internal func itReadsComputedColors() {
		#expect(color("rgb(255, 255, 255)") == [255, 255, 255, 1])
		#expect(color("rgba(0, 0, 0, 0)") == [0, 0, 0, 0])
		#expect(color("rgba(10, 20, 30, 0.5)") == [10, 20, 30, 0.5])
		#expect(color("rgb(10 20 30 / 50%)") == [10, 20, 30, 0.5])
		#expect(color("transparent") == [0, 0, 0, 0])
		// A color space getComputedStyle keeps as written is unknown, so nothing is cleared for it.
		#expect(color("oklch(0.7 0.1 200)") == nil)
		#expect(color("") == nil)
	}

	@Test
	internal func itTellsImagesFromGradients() {
		#expect(text("imageKind", "none") == "none")
		#expect(text("imageKind", "linear-gradient(rgb(255, 255, 255), rgb(0, 0, 0))") == "gradient")
		#expect(text("imageKind", "url(\"https://example.com/a.png\")") == "image")
		#expect(text("imageKind", "linear-gradient(rgba(0, 0, 0, 0.2), rgba(0, 0, 0, 0)), url(\"a.png\")") == "image")
		#expect(flag("gradientIsOpaque", "linear-gradient(rgb(255, 255, 255), rgb(240, 240, 240))") == true)
		#expect(flag("gradientIsOpaque", "linear-gradient(rgba(255, 255, 255, 0.3), rgba(0, 0, 0, 0))") == false)
		#expect(flag("gradientIsOpaque", "radial-gradient(rgb(255, 255, 255), transparent)") == false)
	}

	// MARK: - Classification

	@Test
	internal func theRootLosesAnOpaqueColorButNeverAnImage() {
		#expect(classify(.root(background: white)) == "color/root")
		#expect(classify(.root(background: white, image: "linear-gradient(rgb(255, 255, 255), rgb(230, 230, 240))")) == "all/root")
		// A subtle see-through gradient over the ground stays; the color under it goes.
		#expect(classify(.root(background: white, image: "linear-gradient(rgba(0, 0, 255, 0.1), rgba(0, 0, 0, 0))")) == "color/root")
		#expect(classify(.root(background: white, image: "url(\"paper.png\")")) == "keep/image")
		#expect(classify(.root(background: transparent)) == "none/clear")
	}

	@Test
	internal func aFullPageContainerIsTheGround() {
		// Body and html paint nothing: the first tall, full-width wrapper is the page.
		#expect(classify(.element("div", background: white, width: 1, height: 3, depth: 1)) == "color/container")
		#expect(classify(.element("main", background: white, width: 1, height: 0.8, depth: 2)) == "color/container")
		// Too deep, or too short, to be the page itself.
		#expect(classify(.element("div", background: white, width: 1, height: 3, depth: 5)) == "keep/band")
		#expect(classify(.element("div", background: white, width: 1, height: 0.2, depth: 1)) == "keep/band")
	}

	@Test
	internal func aWideBlockInThePagesColorIsTheGroundAndAnotherColorIsContent() {
		let page = Page(color: white)
		#expect(classify(.element("header", background: white, width: 1, height: 0.1, depth: 1), page: page) == "color/page")
		#expect(classify(.element("section", background: [252, 252, 252, 1], width: 1, height: 0.5, depth: 2), page: page) == "color/page")
		// A dark hero band or footer is the site's content.
		#expect(classify(.element("footer", background: [20, 20, 30, 1], width: 1, height: 0.3, depth: 1), page: page) == "keep/band")
	}

	@Test
	internal func contentSurfacesKeepTheirBackgrounds() {
		let page = Page(color: white)
		#expect(classify(.element("pre", background: [246, 248, 250, 1], width: 1, height: 0.3, depth: 3), page: page) == "keep/content")
		#expect(classify(.element("div", background: white, width: 0.95, height: 0.4, depth: 2, radius: 12), page: page) == "keep/card")
		#expect(classify(.element("div", background: white, width: 0.95, height: 0.4, depth: 2, shadow: true), page: page) == "keep/card")
		#expect(classify(.element("article", background: white, width: 0.5, height: 2, depth: 2), page: page) == "keep/narrow")
		#expect(classify(.element("div", background: white, width: 0.6, height: 0.6, depth: 1, role: "dialog"), page: page) == "keep/dialog")
		#expect(classify(.element("div", background: white, width: 1, height: 1, depth: 1, modal: true), page: page) == "keep/dialog")
	}

	@Test
	internal func mediaAndImagesAreNeverCleared() {
		for tag in ["img", "video", "canvas", "svg", "iframe", "picture"] {
			#expect(classify(.element(tag, background: white, width: 1, height: 1, depth: 1)) == "keep/media", "\(tag)")
		}
		#expect(classify(.element("div", background: white, width: 1, height: 1, depth: 1, image: "url(\"hero.jpg\")")) == "keep/image")
	}

	@Test
	internal func floatingBarsStayAndABackdropLayerGoes() {
		let page = Page(color: white)
		// A sticky header in the page's color would let the page scroll visibly under its text.
		#expect(classify(.element("header", background: white, width: 1, height: 0.08, depth: 1, position: "sticky"), page: page) == "keep/floating")
		#expect(classify(.element("nav", background: white, width: 1, height: 0.08, depth: 1, position: "fixed", zIndex: 10), page: page) == "keep/floating")
		#expect(classify(.element("div", background: white, width: 1, height: 1, depth: 1, position: "fixed", zIndex: -1), page: page) == "color/backdrop")
	}

	@Test
	internal func translucentLayersStay() {
		let page = Page(color: white)
		#expect(classify(.element("div", background: [0, 0, 0, 0.4], width: 1, height: 1, depth: 1, position: "fixed", zIndex: 100), page: page) == "none/translucent")
		#expect(classify(.element("div", background: [255, 255, 255, 0.6], width: 1, height: 2, depth: 1), page: page) == "none/translucent")
		#expect(classify(.element("div", background: transparent, width: 1, height: 2, depth: 1), page: page) == "none/clear")
	}

	// MARK: - Readability

	@Test
	internal func itAppliesOnlyWhereTheTextReadsOverTheWindow() {
		let dark: [Double] = [17, 17, 17, 1]
		let light: [Double] = [230, 230, 230, 1]
		#expect(applies(dark, isDark: false))
		#expect(!applies(dark, isDark: true))
		#expect(applies(light, isDark: true))
		#expect(!applies(light, isDark: false))
		// Mid-gray text reads over neither well enough.
		#expect(!applies([128, 128, 128, 1], isDark: false))
		#expect(!applies([128, 128, 128, 1], isDark: true))
		#expect(!applies(nil, isDark: false))
	}

	// MARK: - The script

	/// The document-start script runs anywhere without throwing: outside a page it does nothing.
	@Test
	internal func theDocumentStartScriptIsValid() throws {
		let context = try #require(JSContext())
		context.evaluateScript(TransparentPageStyles.documentStartScript)
		#expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
		#expect(TransparentPageStyles.documentStartScript.contains(TransparentPageStyles.attribute))
		#expect(TransparentPageStyles.css.hasPrefix(TransparentPageStyles.marker + " {}"))
	}

	// MARK: - On a page

	private static let page: String = """
	<!doctype html>
	<html><head><style>
	html { background: #fff; }
	body { margin: 0; color: #111; background: #fff; }
	#app { background: #fff !important; min-height: 100vh; }
	header { background: #fff; height: 60px; }
	.bar { position: sticky; top: 0; background: #fff; height: 40px; }
	.card { background: #fff; border-radius: 12px; width: 300px; height: 100px; }
	pre { background: #f6f8fa; }
	.hero { background: #eee url("hero.png"); height: 100px; }
	footer { background: #123; color: #eee; height: 120px; }
	.scrim { position: fixed; inset: 0; background: rgba(0, 0, 0, 0.4); z-index: 5; }
	</style></head><body>
	<div id="app"><div class="bar">Bar</div><header>Header</header><div class="card">Card</div>
	<pre>let code = 1</pre><div class="hero">Hero</div><footer>Footer</footer></div>
	<div class="scrim"></div>
	</body></html>
	"""

	/// The walker marks the page's ground, html, body, the full-page wrapper and a header in the
	/// page's color, and leaves the sticky bar, the card, the code block, the image, the dark
	/// footer and the translucent scrim as the site draws them.
	@MainActor
	@Test
	internal func itClearsThePagesGroundAndKeepsItsContent() async throws {
		let page = try await WebPage(html: Self.page, isDark: false)
		try await page.waitFor("return document.body.hasAttribute('\(TransparentPageStyles.attribute)');")
		let marked: [String] = try await page.run("""
		return Array.from(document.querySelectorAll('[\(TransparentPageStyles.attribute)]'))
			.map((element) => element.id ? '#' + element.id : element.localName);
		""")
		#expect(marked == ["html", "body", "#app", "header"])

		let backgrounds: [String] = try await page.run("""
		return ['body', '#app', '.card', 'pre', 'footer'].map((selector) => getComputedStyle(document.querySelector(selector)).backgroundColor);
		""")
		#expect(backgrounds == ["rgba(0, 0, 0, 0)", "rgba(0, 0, 0, 0)", "rgb(255, 255, 255)", "rgb(246, 248, 250)", "rgb(17, 34, 51)"])
		let image: String = try await page.run("return getComputedStyle(document.querySelector('.hero')).backgroundImage;")
		#expect(image.contains("hero.png"))
	}

	/// Dark text over a dark window wouldn't read: the page keeps its ground.
	@MainActor
	@Test
	internal func aLightPageInADarkWindowKeepsItsGround() async throws {
		let page = try await WebPage(html: Self.page, isDark: true)
		try await page.waitFor("return document.readyState === 'complete' && !!globalThis.__arxTransparentPages;")
		let count: Int = try await page.run("globalThis.__arxTransparentPages.run(); return document.querySelectorAll('[\(TransparentPageStyles.attribute)]').length;")
		#expect(count == 0)
		let background: String = try await page.run("return getComputedStyle(document.body).backgroundColor;")
		#expect(background == "rgb(255, 255, 255)")
	}

	// MARK: - Helpers

	private let white: [Double] = [255, 255, 255, 1]
	private let transparent: [Double] = [0, 0, 0, 0]

	private struct Page {
		var color: [Double]?
	}

	private struct Descriptor {
		var values: [String: Any]

		static func root(
			background: [Double],
			image: String = "none"
		) -> Self {
			.init(values: [
				"tag": "body", "role": "", "modal": false, "isRoot": true, "depth": 0, "width": 1, "height": 1,
				"position": "static", "zIndex": NSNull(), "background": TransparentPageStylesTests.color(background),
				"image": image, "radius": 0, "shadow": false,
			])
		}

		static func element(
			_ tag: String,
			background: [Double],
			width: Double,
			height: Double,
			depth: Int,
			radius: Double = 0,
			shadow: Bool = false,
			role: String = "",
			modal: Bool = false,
			position: String = "static",
			zIndex: Int? = nil,
			image: String = "none"
		) -> Self {
			.init(values: [
				"tag": tag, "role": role, "modal": modal, "isRoot": false, "depth": depth, "width": width,
				"height": height, "position": position, "zIndex": zIndex.map { $0 as Any } ?? NSNull(),
				"background": TransparentPageStylesTests.color(background), "image": image, "radius": radius,
				"shadow": shadow,
			])
		}
	}

	private static func color(_ values: [Double]) -> [String: Double] {
		["r": values[0], "g": values[1], "b": values[2], "a": values[3]]
	}

	private var core: JSValue { context.objectForKeyedSubscript("__core") }

	private func call(_ name: String, _ argument: Any) -> Any? {
		core.objectForKeyedSubscript(name).call(withArguments: [argument])?.toObject()
	}

	private func text(_ name: String, _ argument: String) -> String? {
		core.objectForKeyedSubscript(name).call(withArguments: [argument])?.toString()
	}

	private func flag(_ name: String, _ argument: String) -> Bool? {
		core.objectForKeyedSubscript(name).call(withArguments: [argument])?.toBool()
	}

	private func color(_ text: String) -> [Double]? {
		guard let object = call("parseColor", text) as? [String: Any] else { return nil }

		return ["r", "g", "b", "a"].compactMap { (object[$0] as? NSNumber)?.doubleValue }
	}

	private func classify(
		_ descriptor: Descriptor,
		page: Page = .init()
	) -> String {
		let pageValue: [String: Any] = ["color": page.color.map { Self.color($0) as Any } ?? NSNull()]
		let result = core.objectForKeyedSubscript("classify").call(withArguments: [descriptor.values, pageValue])
		let action = result?.objectForKeyedSubscript("action").toString() ?? "?"
		let reason = result?.objectForKeyedSubscript("reason").toString() ?? "?"
		return "\(action)/\(reason)"
	}

	private func applies(
		_ text: [Double]?,
		isDark: Bool
	) -> Bool {
		let value: Any = text.map { Self.color($0) as Any } ?? NSNull()
		return core.objectForKeyedSubscript("applies").call(withArguments: [value, isDark])?.toBool() ?? false
	}

	/// A page at `https://www.example.com/` loaded offscreen in a light or dark view, with the
	/// document-start script in the client world.
	@MainActor
	private final class WebPage {
		let view: WKWebView
		let window: NSWindow

		init(
			html: String,
			isDark: Bool
		) async throws {
			let configuration = WKWebViewConfiguration()
			configuration.websiteDataStore = .nonPersistent()
			configuration.userContentController.addUserScript(WKUserScript(
				source: TransparentPageStyles.documentStartScript,
				injectionTime: .atDocumentStart,
				forMainFrameOnly: true,
				in: .defaultClient
			))
			view = WKWebView(frame: .init(x: 0, y: 0, width: 640, height: 480), configuration: configuration)
			view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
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
