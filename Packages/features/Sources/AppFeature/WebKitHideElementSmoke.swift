#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import ElementPicker
import Foundation
import MainFeature
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-hide-element` phase (DEV-1019), run only when the runner sets
/// `ARX_WEBKIT_HIDE_ELEMENT_SMOKE`: Hide Element on a page forced into WebKit, with Arx's own
/// picker and the profile's own store, as on a Chromium page.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, so the router moves the
/// tab to WebKit. Then:
///
/// 1. Hide Element, as ⇧⌘H sends it, opens the mode, and the picker's view covers the WebKit page.
/// 2. A pick, through the picker's own hook, hides the banner, and its line reaches the profile's
///    hidden elements. Done closes the mode.
/// 3. After a reload the banner is hidden as the document starts.
/// 4. Show, as the site menu sends it, takes the line out: the banner comes back on the open page,
///    with no reload.
///
/// It ends with nothing hidden, the tab in Chromium and the WebKit list restored.
@MainActor
internal enum WebKitHideElementSmoke {
	internal static let page: String = "webkit-hide-element.html"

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
		guard engine.elementHidingIsAvailable() else { throw Failure.unavailable }

		let address = try Self.address(page, on: listedHost, baseURL: baseURL)
		let unlisted = try Self.address(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		let saved = store.settings.webKitPages
		var line: String?
		defer {
			store.settings.$webKitPages.withLock { $0 = saved }
			if let line { _ = engine.showHiddenElement(tab.id, line) }
		}
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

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
		guard let webKitPage = pages.page(tab.id) else { throw Failure.noWebKitPage }
		guard try await display(of: ".arx-banner", on: webKitPage) != "none" else {
			throw Failure.timedOut("The banner was hidden before anything was picked")
		}
		print("ARX_WEBKIT_HIDE_ELEMENT_SMOKE in WebKit")

		// ⇧⌘H, as the menu sends it.
		store.send(.ui(.command(.hideElement, .window(store.main.id, paneID: store.main.viewer.activePaneID))))
		try await wait("Hide Element's mode did not open over the WebKit page") {
			store.hideElementSessions[id: tab.id]?.isFinishing == false
				&& ElementPicker.inputView(over: webKitPage.webView) != nil
		}
		print("ARX_WEBKIT_HIDE_ELEMENT_SMOKE picker open")

		guard await webKitPage.pickElementForTesting(".arx-banner") == "active"
		else { throw Failure.timedOut("The picker didn't take the pick") }
		try await waitAsync("The pick's line did not reach the profile") {
			let hidden = await engine.hiddenElements(tab.id)
			line = hidden?.filters(for: listedHost).first
			return line != nil
		}
		try await waitAsync("The banner did not go") {
			(try? await display(of: ".arx-banner", on: webKitPage)) == "none"
		}
		store.send(.hideElementSessions(.element(id: tab.id, action: .ui(.done))))
		try await wait("Done did not end the mode") {
			store.hideElementSessions[id: tab.id] == nil && ElementPicker.inputView(over: webKitPage.webView) == nil
		}
		print("ARX_WEBKIT_HIDE_ELEMENT_SMOKE hidden and saved")

		try await engine.command(tab.id, .reload)
		try await wait("The page did not load again") {
			engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		guard
			try await display(of: ".arx-banner", on: webKitPage) == "none",
			try await display(of: ".arx-keep", on: webKitPage) != "none"
		else { throw Failure.timedOut("After a reload the banner showed, or the paragraph went") }
		print("ARX_WEBKIT_HIDE_ELEMENT_SMOKE hidden after reload")

		// Show, as the site menu's row sends it: back at once, in the same document.
		_ = try await webKitPage.webView.evaluateJavaScript("window.arxSmokeDocument = 'kept'; true")
		guard let shown = line, engine.showHiddenElement(tab.id, shown)
		else { throw Failure.timedOut("Show was refused") }
		line = nil
		try await waitAsync("Show did not bring the banner back") {
			(try? await display(of: ".arx-banner", on: webKitPage)) != "none"
		}
		guard try await webKitPage.webView.evaluateJavaScript("window.arxSmokeDocument") as? String == "kept"
		else { throw Failure.timedOut("Show reloaded the page") }
		print("ARX_WEBKIT_HIDE_ELEMENT_SMOKE shown again")

		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_HIDE_ELEMENT_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// The computed `display` of the first element `selector` finds, read in the page's own world.
	private static func display(
		of selector: String,
		on page: WebKitPage
	) async throws -> String {
		let data = try JSONSerialization.data(withJSONObject: [selector])
		let literal = String(decoding: data, as: UTF8.self).dropFirst().dropLast()
		let value = try await page.webView.evaluateJavaScript(
			"(() => { const element = document.querySelector(\(literal)); return element ? getComputedStyle(element).display : ''; })()"
		)
		return value as? String ?? ""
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
		case unavailable
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit Hide Element fixture isn't a loopback tab with a listable page"
			case .unavailable: "The engine has no Hide Element"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
