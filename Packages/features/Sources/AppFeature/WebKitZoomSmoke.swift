#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import MainFeature
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-zoom` phase (DEV-1360), run only when the runner sets
/// `ARX_WEBKIT_ZOOM_SMOKE`: a WebKit page's zoom is the site's, kept in the profile's site
/// settings as a Chromium tab's is.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, so the router moves the
/// tab to WebKit. Then:
///
/// 1. Zoom In, as ⌘+ sends it, sets the page to 110% and writes 110% for `localhost` to the
///    profile's site settings.
/// 2. A change to the site's zoom from elsewhere (Settings › Site Settings) reaches the open page,
///    which lays out at 150%: its CSS viewport narrows by as much.
/// 3. Reset Zoom, as the site menu sends it, takes the site's level away and the page returns to
///    100%.
/// 4. With 125% stored while the tab is back in Chromium, the listed address opens a new WebKit
///    page at 125%.
///
/// It ends with the site's zoom removed, the tab in Chromium and the WebKit list restored.
@MainActor
internal enum WebKitZoomSmoke {
	internal static let page: String = "webkit-zoom.html"

	/// The listed site: the fixture's other loopback name.
	internal static let listedHost: String = "localhost"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow,
		baseURL: URL
	) async throws {
		guard let tab = store.main.viewer.item.tab else { throw Failure.invalidFixture }
		guard engine.siteSettingsAreAvailable() else { throw Failure.noSiteSettings }

		let profile = tab.profileID
		let address = try Self.address(page, on: listedHost, baseURL: baseURL)
		let unlisted = try Self.address(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		let saved = store.settings.webKitPages
		defer {
			store.settings.$webKitPages.withLock { $0 = saved }
			Task { _ = try? await engine.changeSiteSettings(profile, .setZoom(host: listedHost, factor: nil)) }
		}
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

		// No level of the fixture's own from an earlier run.
		_ = try await engine.changeSiteSettings(profile, .setZoom(host: listedHost, factor: nil))
		let defaultZoom = try await engine.siteSettings(profile).defaultZoom

		try await wait("The tab's Chromium page did not finish loading") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		try await engine.command(tab.id, .navigate(address))
		let first = try await webKitPage(tab.id, at: address, engine: engine, pageEngines: pageEngines, pages: pages, window: window)
		try await wait("The WebKit page did not open at the profile's default zoom") {
			SiteSettings.sameZoom(first.zoom, defaultZoom)
		}
		let defaultWidth = try await viewportWidth(first)
		print("ARX_WEBKIT_ZOOM_SMOKE in WebKit")

		// ⌘+ from the default, which is 100% unless Settings changed it.
		let zoomedIn = PageZoom.zoomIn.factor(from: defaultZoom, default: defaultZoom) ?? defaultZoom
		try await engine.command(tab.id, .zoom(.zoomIn))
		guard SiteSettings.sameZoom(first.zoom, zoomedIn)
		else { throw Failure.timedOut("Zoom In set the page to \(first.zoom), not \(zoomedIn)") }

		try await waitAsync("Zoom In was not remembered for the site") {
			let stored = try? await engine.siteSettings(profile).zoom(for: listedHost)
			return stored.map { SiteSettings.sameZoom($0, zoomedIn) } == true
		}
		print("ARX_WEBKIT_ZOOM_SMOKE remembered")

		// Settings › Site Settings, or a Chromium tab of the site, changes it.
		_ = try await engine.changeSiteSettings(profile, .setZoom(host: listedHost, factor: 1.5))
		try await wait("The site's new zoom did not reach the open page") {
			SiteSettings.sameZoom(first.zoom, 1.5)
		}
		let zoomedWidth = try await viewportWidth(first)
		let ratio = defaultWidth / max(zoomedWidth, 1)
		guard abs(ratio - 1.5 / defaultZoom) < 0.1 else {
			throw Failure.timedOut("At 150% the page's viewport is \(zoomedWidth) CSS pixels, from \(defaultWidth)")
		}
		print("ARX_WEBKIT_ZOOM_SMOKE followed the site")

		// The site menu's Reset Zoom.
		_ = try await engine.changeSiteSettings(profile, .setZoom(host: listedHost, factor: nil))
		try await wait("Reset Zoom did not return the page to the default") {
			SiteSettings.sameZoom(first.zoom, defaultZoom)
		}
		print("ARX_WEBKIT_ZOOM_SMOKE reset")

		// Stored while the tab is in Chromium, then applied as the next WebKit page loads.
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		_ = try await engine.changeSiteSettings(profile, .setZoom(host: listedHost, factor: 1.25))
		try await engine.command(tab.id, .navigate(address))
		let second = try await webKitPage(tab.id, at: address, engine: engine, pageEngines: pageEngines, pages: pages, window: window)
		guard second !== first else { throw Failure.timedOut("The tab kept its first WebKit page after leaving WebKit") }

		try await wait("The new WebKit page did not open at the site's zoom") {
			SiteSettings.sameZoom(second.zoom, 1.25)
		}
		print("ARX_WEBKIT_ZOOM_SMOKE applied on load")

		_ = try await engine.changeSiteSettings(profile, .setZoom(host: listedHost, factor: nil))
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_ZOOM_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// The tab's WebKit page once it shows `address` in `window`.
	private static func webKitPage(
		_ id: BrowserCore.Tab.ID,
		at address: URL,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow
	) async throws -> WebKitPage {
		try await wait("The listed fixture did not open in WebKit") {
			guard
				pageEngines.engine(id) == .webKit,
				let view = pages.page(id)?.webView,
				let navigation = engine.snapshot(id)?.navigation
			else { return false }

			return !navigation.isLoading
			&& navigation.url?.host() == listedHost
			&& navigation.url?.path() == address.path()
			&& view.window === window
		}
		guard let page = pages.page(id) else { throw Failure.noWebKitPage }
		return page
	}

	/// The page's CSS viewport width, which shrinks as its zoom grows.
	private static func viewportWidth(_ page: WebKitPage) async throws -> Double {
		guard let width = try await page.webView.evaluateJavaScript("window.innerWidth") as? Double
		else { throw Failure.noWebKitPage }
		return width
	}

	/// The fixture's `file` on `host`, at the base URL's port.
	private static func address(
		_ file: String,
		on host: String,
		baseURL: URL
	) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: file)
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw Failure.invalidFixture }

		parts.host = host
		parts.fragment = nil
		parts.query = nil
		guard let url = parts.url else { throw Failure.invalidFixture }
		return url
	}

	private static func wait(
		_ message: String,
		_ condition: () -> Bool
	) async throws {
		for _ in 0 ..< 200 {
			if condition() { return }
			try await Task.sleep(for: .milliseconds(100))
		}
		throw Failure.timedOut(message)
	}

	private static func waitAsync(
		_ message: String,
		_ condition: () async -> Bool
	) async throws {
		for _ in 0 ..< 100 {
			if await condition() { return }
			try await Task.sleep(for: .milliseconds(100))
		}
		throw Failure.timedOut(message)
	}

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case noSiteSettings
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit zoom fixture isn't a loopback tab with a listable page"
			case .noSiteSettings: "The engine has no site settings"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
