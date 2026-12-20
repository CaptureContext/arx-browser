import BrowserCore
import BrowserEngineClient
import Foundation
import PageReaderClient
import Testing
import AppKit
import WebKit

@testable import WebKitBrowserEngine

/// DEV-1369: reading mode's own article scripts read a real WebKit page in Arx's script world, and
/// dark pages darken it with Arx's stylesheet and restore it without a reload.
@Suite(.serialized)
@MainActor
internal struct WebKitPageReadingTests {
	private static let paragraph: String = """
	The lighthouse keeper climbed the spiral stairs every evening, counting the steps as his father \
	had, and wound the clockwork that turned the great lens. Ships far out at sea saw the beam sweep \
	across the water and knew the rocks were near, and the keeper wrote each night in his log.
	"""

	private static let article: String = """
	<html lang=en><head><title>The keeper</title><meta name=author content="Ada Writer"></head>
	<body style="background: #fff; color: #222">
	<nav><a href="/">Home</a> <a href="/news">News</a></nav>
	<article><h1>The keeper</h1>
	\(String(repeating: "<p>\(paragraph)</p>\n", count: 8))
	</article>
	<footer>Footer links</footer>
	<script>window.loads = (window.loads || 0) + 1; var __arxDarkPages = 'the page';</script>
	</body></html>
	"""

	private static let darkSite: String = """
	<html><head><title>Night</title></head>
	<body style="background: #111; color: #eee"><p>Already dark.</p></body></html>
	"""

	/// DEV-1562: a light page whose script makes it dark 300 ms after it loads.
	private static let lateDarkSite: String = """
	<html><head><title>Late</title><style>
	body { background: #fff; color: #222; } .dark body { background: #111; color: #eee; }
	</style></head>
	<body><p>Dark a moment later.</p>
	<script>addEventListener('load', () => setTimeout(() => document.documentElement.classList.add('dark'), 300));</script>
	</body></html>
	"""

	/// DEV-1562: the body paints nothing; a wrapper the size of the page draws it dark.
	private static let darkWrapperSite: String = """
	<html><head><title>Wrapper</title></head>
	<body style="margin: 0"><div style="background: #101418; color: #eee; min-height: 100vh"><p>An app.</p></div></body></html>
	"""

	/// DEV-1562: a light page under a dark banner as tall as the window.
	private static let darkBannerSite: String = """
	<html><head><title>Banner</title></head>
	<body style="margin: 0; background: #fff; color: #222">
	<div style="background: #101418; color: #eee; height: 100vh">A banner</div>
	<div style="height: 400vh"><p>The page.</p></div></body></html>
	"""

	private static let schemeSite: String = """
	<html><head><title>Scheme</title><meta name=color-scheme content="dark"></head>
	<body><p>Dark by its color scheme.</p></body></html>
	"""

	private func loadedPage(
		_ path: String = "/",
		tone: PageTone? = nil
	) async throws -> (WebKitPage, LoopbackPageServer) {
		let server = try LoopbackPageServer(pages: [
			"/": Self.article,
			"/night": Self.darkSite,
			"/scheme": Self.schemeSite,
			"/late": Self.lateDarkSite,
			"/wrapper": Self.darkWrapperSite,
			"/banner": Self.darkBannerSite,
		])
		let base = try await server.start()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: false,
			dataStore: .nonPersistent(),
			swipes: false
		)
		page.webView.frame = .init(x: 0, y: 0, width: 800, height: 600)
		if let tone { page.darkening.tone = { _ in tone } }
		page.load(base.appending(path: path))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		return (page, server)
	}

	/// The scripts as the router runs them: in Arx's own world.
	private func evaluate(_ page: WebKitPage) -> BrowserEngineClient.EvaluateScript {
		{ _, script, maximumBytes, timeout, _ throws(BrowserDeveloperFailure) in
			try await page.evaluate(script, in: WebKitPage.scriptWorld, maximumBytes: maximumBytes, timeout: .milliseconds(timeout))
		}
	}

	private func pageValue(_ expression: String, on page: WebKitPage) async throws -> String? {
		let outcome = try await page.webView.evaluateJavaScript("JSON.stringify(\(expression))")
		return outcome as? String
	}

	private func rootFilter(_ page: WebKitPage) async throws -> String? {
		try await pageValue("getComputedStyle(document.documentElement).filter", on: page)
	}

	private func wait(
		_ seconds: Double = 5,
		until condition: () async -> Bool
	) async throws {
		for _ in 0 ..< Int(seconds * 50) where !(await condition()) {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(await condition())
	}

	// MARK: - Reader

	@Test
	internal func theReaderReadsTheArticleInArxsWorld() async throws {
		let (page, server) = try await loadedPage()
		defer {
			page.close()
			server.stop()
		}

		let tab = Tab.ID(rawValue: UUID())
		#expect(await PageReader.isReadable(tab, evaluate: evaluate(page)))
		let article = try #require(await PageReader.article(tab, evaluate: evaluate(page)))
		#expect(article.title == "The keeper")
		#expect(article.url.host() == "127.0.0.1")
		#expect(article.language == "en")
		#expect(article.html.contains("lighthouse keeper climbed"))
		#expect(!article.html.contains("Footer links"))

		// The page's own variable of the same name is the page's: Arx's world has its own.
		#expect(try await pageValue("window.__arxDarkPages", on: page) == "\"the page\"")
	}

	// MARK: - Dark pages

	@Test
	internal func aDarkenedSiteStartsDarkAndRestoresWithoutAReload() async throws {
		let (page, server) = try await loadedPage(tone: .dark)
		defer {
			page.close()
			server.stop()
		}

		try await wait { await page.showsDarkPageStylesheet() }
		#expect(try await rootFilter(page)?.contains("invert") == true)
		#expect(page.webView.appearance?.name == .darkAqua)
		// Images keep their own colors.
		let image = "(() => { const image = document.body.appendChild(document.createElement('img')); return getComputedStyle(image).filter; })()"
		#expect(try await pageValue(image, on: page)?.contains("invert(1)") == true)

		page.darkening.tone = nil
		page.applyDarkPages()
		try await wait { await !page.showsDarkPageStylesheet() }
		#expect(try await rootFilter(page) == "\"none\"")
		#expect(page.webView.appearance == nil)
		#expect(try await pageValue("window.loads", on: page) == "1")

		// And darkens again, still without a reload.
		page.darkening.tone = { _ in .dark }
		page.applyDarkPages()
		try await wait { await page.showsDarkPageStylesheet() }
		#expect(try await pageValue("window.loads", on: page) == "1")
	}

	/// The page draws dark: its white background, the canvas beyond the body included, comes out
	/// near black.
	@Test
	internal func aDarkenedPageDrawsDark() async throws {
		let (page, server) = try await loadedPage(tone: .dark)
		defer {
			page.close()
			server.stop()
		}

		try await wait { await page.showsDarkPageStylesheet() }
		let window = NSWindow(contentRect: page.webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
		window.contentView = page.webView
		defer { window.contentView = nil }

		func brightness(at point: CGPoint) async throws -> CGFloat {
			let image = try await page.webView.takeSnapshot(configuration: nil)
			let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
			let scale = CGFloat(bitmap.pixelsWide) / image.size.width
			let color = try #require(bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale)))
			return color.usingColorSpace(.sRGB)?.brightnessComponent ?? 1
		}

		// The page's margin, and the canvas below a short page.
		#expect(try await brightness(at: .init(x: 2, y: 2)) < 0.3)
		_ = try await page.webView.evaluateJavaScript("document.body.innerHTML = '<p>Short</p>'; true")
		try await Task.sleep(for: .milliseconds(100))
		#expect(try await brightness(at: .init(x: 400, y: 580)) < 0.3)

		page.darkening.tone = nil
		page.applyDarkPages()
		try await wait { await !page.showsDarkPageStylesheet() }
		#expect(try await brightness(at: .init(x: 400, y: 580)) > 0.9)
	}

	@Test
	internal func aSiteThatsOffStaysLight() async throws {
		let (page, server) = try await loadedPage(tone: .original)
		defer {
			page.close()
			server.stop()
		}

		#expect(await !page.showsDarkPageStylesheet())
		#expect(try await rootFilter(page) == "\"none\"")
		#expect(page.darkening.userScript == nil)
	}

	@Test
	internal func aPageWithItsOwnDarkLookIsLeftAsItIs() async throws {
		for path in ["/night", "/scheme"] {
			let (page, server) = try await loadedPage(path, tone: .dark)
			defer {
				page.close()
				server.stop()
			}

			try await wait { (try? await pageValue("document.readyState", on: page)) == "\"complete\"" }
			try await Task.sleep(for: .milliseconds(100))
			#expect(await !page.showsDarkPageStylesheet(), "\(path)")
			#expect(try await rootFilter(page) == "\"none\"", "\(path)")
		}
	}

	/// DEV-1562: a site drawn dark without saying so, by a wrapper over an empty body, is left
	/// alone under Dark, and its view still asks for a dark theme.
	@Test
	internal func aPageDrawnDarkByAWrapperIsLeftAsItIs() async throws {
		let (page, server) = try await loadedPage("/wrapper", tone: .dark)
		defer {
			page.close()
			server.stop()
		}

		try await wait { await page.drawnTone() == .dark }
		#expect(await !page.showsDarkPageStylesheet())
		#expect(try await rootFilter(page) == "\"none\"")
		#expect(page.webView.appearance?.name == .darkAqua)
	}

	/// DEV-1562: a theme a script applies after the page loaded is seen, and the darkening comes
	/// off once, without a reload.
	@Test
	internal func aThemeAppliedLateIsSeen() async throws {
		let (page, server) = try await loadedPage("/late", tone: .dark)
		defer {
			page.close()
			server.stop()
		}

		// Light at first, so it starts darkened.
		#expect(await page.showsDarkPageStylesheet())
		try await wait { await page.drawnTone() == .dark }
		#expect(await !page.showsDarkPageStylesheet())

		// And it stays off: nothing measures the page back to light.
		try await Task.sleep(for: .milliseconds(400))
		#expect(await !page.showsDarkPageStylesheet())
		#expect(await page.drawnTone() == .dark)
	}

	/// DEV-1562: a dark banner over a light page doesn't make the page dark: the whole document
	/// is measured, not only what's in view.
	@Test
	internal func aDarkBannerOnALightPageIsStillDarkened() async throws {
		let (page, server) = try await loadedPage("/banner", tone: .dark)
		defer {
			page.close()
			server.stop()
		}

		try await wait { await page.drawnTone() == .light }
		#expect(await page.showsDarkPageStylesheet())
	}

	/// DEV-1562: Light mirrors Dark. A light site is left alone, a dark one is lightened, and
	/// the view asks for a light theme either way.
	@Test
	internal func lightLeavesALightPageAloneAndLightensADarkOne() async throws {
		let (light, lightServer) = try await loadedPage(tone: .light)
		defer {
			light.close()
			lightServer.stop()
		}
		try await wait { await light.drawnTone() == .light }
		#expect(await !light.showsDarkPageStylesheet())
		#expect(light.webView.appearance?.name == .aqua)

		for path in ["/night", "/wrapper"] {
			let (dark, darkServer) = try await loadedPage(path, tone: .light)
			defer {
				dark.close()
				darkServer.stop()
			}
			try await wait { await dark.showsDarkPageStylesheet() }
			#expect(await dark.drawnTone() == .dark, "\(path)")
			#expect(try await rootFilter(dark)?.contains("invert") == true, "\(path)")
			#expect(dark.webView.appearance?.name == .aqua, "\(path)")

			// Measuring again doesn't see its own lightening.
			dark.applyDarkPages()
			try await Task.sleep(for: .milliseconds(200))
			#expect(await dark.showsDarkPageStylesheet(), "\(path)")
		}
	}

	/// DEV-1562: changing an open page's tone restyles it without a reload, both ways.
	@Test
	internal func aPageChangesToneWithoutAReload() async throws {
		let (page, server) = try await loadedPage(tone: .dark)
		defer {
			page.close()
			server.stop()
		}
		try await wait { await page.showsDarkPageStylesheet() }

		page.darkening.tone = { _ in .light }
		page.applyDarkPages()
		try await wait { await !page.showsDarkPageStylesheet() }
		#expect(page.webView.appearance?.name == .aqua)
		#expect(page.darkening.userScript?.tone == .light)
		#expect(try await pageValue("window.loads", on: page) == "1")
	}

	@Test
	internal func turningItOffKeepsThePagesOtherScripts() async throws {
		let (page, server) = try await loadedPage(tone: .dark)
		defer {
			page.close()
			server.stop()
		}

		let controller = page.webView.configuration.userContentController
		let others = controller.userScripts.filter { $0 !== page.darkening.userScript?.script }
		#expect(page.darkening.userScript != nil)

		page.darkening.tone = nil
		page.applyDarkPages()
		#expect(page.darkening.userScript == nil)
		#expect(controller.userScripts.count == others.count)
		#expect(zip(controller.userScripts, others).allSatisfy { $0 === $1 })
	}

	@Test
	internal func pagesFollowTheirProfilesSites() async throws {
		let pages = WebKitPages(stores: .inMemory)
		let profile = Profile.ID(rawValue: UUID())
		let tab = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com")!)
		)
		let page = pages.make(tab, isPrivate: false)
		defer { pages.close(tab.id) }

		let netflix = try #require(URL(string: "https://www.netflix.com/browse"))
		let news = try #require(URL(string: "https://news.example/"))
		#expect(page.tone(netflix) == .original)

		pages.setDarkPages(.init(isActive: true, offSites: [profile: ["netflix.com"]], lightSites: [profile: ["notes.example"]]))
		#expect(page.tone(netflix) == .original)
		#expect(page.tone(news) == .dark)
		#expect(page.tone(URL(string: "https://notes.example/a")) == .light)

		// A page made afterwards follows it too.
		let later = pages.make(
			Tab(id: .init(rawValue: UUID()), profileID: profile, restoration: .init(title: "", url: news)),
			isPrivate: false
		)
		defer { pages.close(later.tabID) }
		#expect(later.tone(news) == .dark)

		pages.setDarkPages(.off)
		#expect(page.tone(news) == .original)
	}
}

/// The router sends reading mode's scripts to a WebKit page's own world, and dark pages to both
/// engines (DEV-1369).
@Suite(.serialized)
@MainActor
internal struct PageEngineRouterReadingTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private func webKitPage(_ fixture: RouterFixture) async throws -> Tab {
		let netflix = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com/browse")!)
		)
		try await fixture.client.open(netflix)
		let page = try #require(fixture.router.pages.page(netflix.id))
		page.webView.loadHTMLString(
			"<html lang=en><title>Netflix</title><p>Watch tonight</p></html>",
			baseURL: URL(string: "https://www.netflix.com/browse")!
		)
		try await fixture.waitFor {
			!page.webView.isLoading && page.webView.url?.host() == "www.netflix.com" && page.webView.title == "Netflix"
		}
		return netflix
	}

	@Test
	internal func readerScriptsRunInTheWebKitPage() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let news = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://news.example/")!)
		)
		try await fixture.client.open(news)

		let text = try await fixture.client.evaluateReaderScript(netflix.id, "return document.querySelector('p').textContent", 1024, 5000)
		#expect(text == .value("\"Watch tonight\""))
		#expect(fixture.chromium.readerScripts.isEmpty)

		// A Chromium tab's stay Chromium's, and other scripts still never reach WebKit.
		#expect(try await fixture.client.evaluateReaderScript(news.id, "return 1", 1024, 5000) == .value("\"chromium\""))
		#expect(fixture.chromium.readerScripts == [news.id])
		await #expect(throws: BrowserDeveloperFailure.unavailable) {
			try await fixture.client.evaluateScript(netflix.id, "return 1", 1024, 5000, { true })
		}
	}

	@Test
	internal func darkPagesReachBothEngines() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let page = try #require(fixture.router.pages.page(netflix.id))

		let on = DarkPagesConfiguration(isActive: true)
		fixture.client.setDarkPages(on)
		#expect(fixture.chromium.darkPages == [on])
		try await fixture.waitFor { page.webView.appearance?.name == .darkAqua }

		fixture.client.setDarkPages(.off)
		#expect(fixture.chromium.darkPages == [on, .off])
		#expect(page.webView.appearance == nil)
	}
}
