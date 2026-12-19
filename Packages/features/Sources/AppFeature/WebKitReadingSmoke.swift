#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import MainFeature
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-reading` phase (DEV-1369), run only when the runner sets
/// `ARX_WEBKIT_READING_SMOKE`: Reader and Dark pages on a WebKit page, as on a Chromium tab.
///
/// The phase lists `localhost` for WebKit and opens the fixture article there, so the router moves
/// the tab to WebKit. Then:
///
/// 1. The page's article check says it has one, and Reader's own key opens the article, read in
///    Arx's script world; the key again leaves it.
/// 2. Dark pages set to Always darken the page with Arx's stylesheet; the Dark Page command turns
///    the site off, which restores the page without a reload, and on again.
///
/// The settings and the WebKit list are restored, and the tab opens the fixture's own unlisted
/// address, which moves it back to Chromium.
@MainActor
internal enum WebKitReadingSmoke {
	internal static let page: String = "webkit-reading.html"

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
		guard let tab = store.main.viewer.item.tab else { throw Failure("The fixture has no tab") }

		let address = try Self.address(page, on: listedHost, baseURL: baseURL)
		let saved = store.settings.webKitPages
		let savedPageLook = store.settings.general.pageLook
		defer {
			store.settings.$webKitPages.withLock { $0 = saved }
			store.settings.$general.withLock { $0.pageLook = savedPageLook }
		}
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		store.settings.$general.withLock { $0.pageLook.choose(.original) }
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure("The fixture isn't listed") }

		try await wait("The tab's Chromium page did not finish loading") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		try await engine.command(tab.id, .navigate(address))
		try await wait("The listed fixture did not open in WebKit") {
			guard
				pageEngines.engine(tab.id) == .webKit,
				let view = pages.page(tab.id)?.webView,
				let navigation = engine.snapshot(tab.id)?.navigation
			else { return false }

			return !navigation.isLoading && navigation.url?.host() == listedHost && view.window === window
		}
		guard let webView = pages.page(tab.id)?.webView else { throw Failure("The tab has no WebKit page") }
		print("ARX_WEBKIT_READING_SMOKE in WebKit")

		// Reader, through its own key, as a person opens it.
		window.makeKeyAndOrderFront(nil)
		try await wait("The WebKit page's article check did not find the article") {
			store.main.viewer.item.isReadable
		}
		try HandCheckSmoke.press(.readingMode, store: store, window: window)
		try await wait("Reader did not show the WebKit page's article") {
			guard case let .article(article) = store.main.viewer.item.reader else { return false }
			return article.title == "The keeper" && article.html.contains("lighthouse keeper climbed")
		}
		try HandCheckSmoke.press(.readingMode, store: store, window: window)
		try await wait("Reader did not close") { store.main.viewer.item.reader == nil }
		print("ARX_WEBKIT_READING_SMOKE read")

		// Dark pages: Always, then the site off and on with the Dark Page command.
		guard store.settings.appearance.darkPagesAvailable else { throw Failure("The engine has no dark pages") }
		func filter() async -> String {
			(try? await webView.evaluateJavaScript("getComputedStyle(document.documentElement).filter") as? String) ?? ""
		}
		func loads() async -> Int {
			(try? await webView.evaluateJavaScript("window.loads") as? Int) ?? 0
		}

		store.settings.$general.withLock { $0.pageLook.choose(.dark) }
		try await waitAsync("Dark pages did not darken the WebKit page") { await filter().contains("invert") }
		print("ARX_WEBKIT_READING_SMOKE darkened")

		let target = AppFeature.CommandTarget.window(store.main.id, paneID: nil)
		store.send(.ui(.command(.darkPage, target)))
		try await waitAsync("Turning the site off did not restore the page") { await filter() == "none" }
		guard await loads() == 1 else { throw Failure("Restoring the page reloaded it") }
		store.send(.ui(.command(.darkPage, target)))
		try await waitAsync("Turning the site on did not darken it again") { await filter().contains("invert") }
		guard await loads() == 1 else { throw Failure("Darkening the page again reloaded it") }
		print("ARX_WEBKIT_READING_SMOKE restored without a reload")

		store.settings.$general.withLock { $0.pageLook = savedPageLook }

		// Back in Chromium, so later phases see their own engine.
		let unlisted = try Self.address(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_READING_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// The fixture's `file` on `host`, at the base URL's port.
	private static func address(
		_ file: String,
		on host: String,
		baseURL: URL
	) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: file)
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw Failure("The fixture's address isn't a URL") }

		parts.host = host
		parts.fragment = nil
		parts.query = nil
		guard let url = parts.url else { throw Failure("The fixture's address isn't a URL") }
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
		throw Failure(message)
	}

	private static func waitAsync(
		_ message: String,
		_ condition: () async -> Bool
	) async throws {
		for _ in 0 ..< 100 {
			if await condition() { return }
			try await Task.sleep(for: .milliseconds(100))
		}
		throw Failure(message)
	}

	internal struct Failure: Error, CustomStringConvertible {
		internal var description: String

		internal init(_ description: String) {
			self.description = description
		}
	}
}
#endif
