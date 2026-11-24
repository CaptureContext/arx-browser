#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import MainFeature
import ViewerItemFeature
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-find` phase (DEV-1358), run only when the runner sets
/// `ARX_WEBKIT_FIND_SMOKE`: find in page on a WebKit page shows the match count and the current
/// match, "2/4", and steps through them as on a Chromium tab.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, so the router moves the
/// tab to WebKit. Through the find bar's own actions (⌘F, typing, ⌘G and ⇧⌘G):
///
/// 1. "kiwi" shows 1/4: two matches in the page in different cases, one in an open shadow root
///    and one in a same-origin frame, which WebKit visits after the page's own text; the hidden
///    one isn't counted.
/// 2. ⌘G steps to 2/4, 3/4, 4/4 and wraps to 1/4; ⇧⌘G wraps back to 4/4.
/// 3. A match the page adds at its top between steps is counted at the next step: ⌘G from the
///    frame's match wraps to it, 1/5.
/// 4. A query with no match shows 0/0, and closing the bar clears the result.
///
/// The tab then opens the fixture's own unlisted address, which moves it back to Chromium, and
/// the WebKit list is restored.
@MainActor
internal enum WebKitFindSmoke {
	internal static let page: String = "webkit-find.html"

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

		let address = try Self.address(page, on: listedHost, baseURL: baseURL)
		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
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

			return !navigation.isLoading
			&& navigation.url?.host() == listedHost
			&& navigation.url?.path() == address.path()
			&& view.window === window
		}

		// The frame's document is written by the page; wait until it has its match.
		guard let webView = pages.page(tab.id)?.webView else { throw Failure.noWebKitPage }
		for _ in 0 ..< 100 {
			let ready = try? await webView.evaluateJavaScript(
				"document.querySelector('iframe')?.contentDocument?.body?.textContent.includes('kiwi') === true"
			) as? Bool
			if ready == true { break }
			try await Task.sleep(for: .milliseconds(100))
		}
		print("ARX_WEBKIT_FIND_SMOKE in WebKit")

		let paneID = store.main.viewer.activePaneID
		func send(_ action: ViewerItemFeature.Action.UI) {
			store.send(.main(.viewer(.panes(.element(id: paneID, action: .item(.ui(action)))))))
		}
		func expect(_ matches: Int, _ active: Int, _ message: String) async throws {
			let expected = BrowserNavigation.FindResult(matches: matches, active: active)
			do {
				try await wait(message) { store.main.viewer.item.navigation.findResult == expected }
			} catch {
				let shown = store.main.viewer.item.navigation.findResult.map { "\($0.active)/\($0.matches)" } ?? "nothing"
				throw Failure.timedOut("\(message): expected \(active)/\(matches), the bar shows \(shown)")
			}
		}

		send(.findPresented)
		send(.findChanged("kiwi"))
		try await expect(4, 1, "Typing kiwi did not show 1/4")
		print("ARX_WEBKIT_FIND_SMOKE counted")

		for active in 2 ... 4 {
			send(.findStepped(forward: true))
			try await expect(4, active, "⌘G did not step to \(active)/4")
		}
		send(.findStepped(forward: true))
		try await expect(4, 1, "⌘G from the last match did not wrap to 1/4")
		send(.findStepped(forward: false))
		try await expect(4, 4, "⇧⌘G from the first match did not wrap to 4/4")
		print("ARX_WEBKIT_FIND_SMOKE stepped")

		// From the frame's match, the last, ⌘G wraps to the page's first: the one just added.
		_ = try await webView.evaluateJavaScript(
			"document.body.insertAdjacentHTML('afterbegin', '<p>A late kiwi.</p>'); true"
		)
		send(.findStepped(forward: true))
		try await expect(5, 1, "A match added between steps was not counted")
		print("ARX_WEBKIT_FIND_SMOKE recounted")

		send(.findChanged("no such fruit"))
		try await expect(0, 0, "A query with no match did not show 0/0")
		send(.findDismissed)
		try await wait("Closing the find bar did not clear the result") {
			store.main.viewer.item.navigation.findResult == nil
		}
		print("ARX_WEBKIT_FIND_SMOKE no match and closed")

		// Back in Chromium, so later phases see their own engine.
		let unlisted = try Self.address(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_FIND_SMOKE_SUCCESS")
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

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit find fixture isn't a loopback tab with a listable page"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
