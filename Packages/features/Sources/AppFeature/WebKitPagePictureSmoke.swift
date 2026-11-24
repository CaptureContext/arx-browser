#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import MainFeature
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-page-picture` phase (DEV-1182), run only when the runner sets
/// `ARX_WEBKIT_PAGE_PICTURE_SMOKE`: Page PiP floats a WebKit page as it floats a Chromium tab.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there in a new tab, so the
/// router shows it in WebKit. The page counts its loads and keeps a counter, so a reload shows.
///
/// 1. The Picture in Picture command, as ⌥⌘P sends it, floats the tab: its WebKit page view moves
///    into Page PiP's window, the same view, and the window's header has the page's address.
/// 2. A script in the floating page counts up there, and the floating window's site menu
///    describes a WebKit page.
/// 3. Return to Tab puts the same page back in the tab's window, not reloaded, its count kept.
/// 4. The tab's menu, Present Tab in Picture in Picture, floats it again, and Page PiP's Close
///    closes the tab: Page PiP ends, and the WebKit page closes with its tab.
///
/// The WebKit list is restored, and the window shows the tab it showed before.
@MainActor
internal enum WebKitPagePictureSmoke {
	internal static let page: String = "webkit-page-picture.html"
	internal static let title: String = "WebKit Page PiP"

	/// The listed site: the fixture's other loopback name.
	internal static let listedHost: String = "localhost"

	private struct Evidence: Decodable, Equatable {
		var load: String
		var count: Int
	}

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let address = try Self.address(baseURL: baseURL)
		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

		// A new tab in the main window, at the listed address: it opens in WebKit.
		store.send(.main(.ui(.openCommand(.newTab))))
		try await wait("The command bar did not open") { store.main.commandBar.isPresented }
		store.send(.main(.commandBar(.ui(.queryChanged(address.absoluteString)))))
		store.send(.main(.commandBar(.ui(.selected("destination")))))
		try await wait("The page did not load") {
			store.main.viewer.item.navigation.title == title && !store.main.viewer.item.navigation.isLoading
		}
		guard let tab = store.main.viewer.item.tab?.id else { throw Failure.timedOut("The page has no tab") }

		// Page PiP's Close closes the tab; anything that stops the phase before that closes it here.
		var closed = false
		defer {
			if store.pagePictureInPicture != nil {
				store.send(.pictureInPicture(.ui(.closePagePictureInPicture(focusesTab: false))))
			}
			if !closed, store.main.viewer.item.tab?.id == tab { store.send(.main(.ui(.closeTab))) }
		}

		try await wait("The page did not open in WebKit, in the window") {
			guard pageEngines.engine(tab) == .webKit, let view = pages.page(tab)?.webView else { return false }
			return view.window === window && !view.isHiddenOrHasHiddenAncestor && view.bounds.width > 0
		}
		guard let view = pages.page(tab)?.webView else { throw Failure.noWebKitPage }
		let before = try await evidence(view)
		print("ARX_WEBKIT_PAGE_PICTURE_SMOKE opened in WebKit")

		// 1. The command floats it: the same view, in Page PiP's window.
		store.send(.ui(.command(.pagePictureInPicture, .window(store.main.id, paneID: store.main.viewer.activePaneID))))
		let panel = try await floats(tab, view: view, at: address, store: store, pages: pages)
		print("ARX_WEBKIT_PAGE_PICTURE_SMOKE floated")

		// 2. The floating page runs and counts; the floating window's menu knows it's WebKit's.
		_ = try await view.evaluateJavaScript("document.getElementById('count').click(); true")
		try await waitAsync("The floating page did not count") { try await evidence(view).count == before.count + 1 }
		guard
			let menu = store.state.floatingSiteMenuPage(.pagePictureInPicture),
			menu.context.usesWebKit,
			menu.context.tabID == tab,
			menu.host == .pagePictureInPicture
		else { throw Failure.timedOut("The floating window's site menu doesn't describe the WebKit page") }
		print("ARX_WEBKIT_PAGE_PICTURE_SMOKE floating page works")

		// 3. Return to Tab: the same page, back in the window, not reloaded.
		store.send(.pictureInPicture(.ui(.closePagePictureInPicture(focusesTab: true))))
		try await wait("Return to Tab did not put the WebKit page back in the window") {
			store.pagePictureInPicture == nil
			&& !panel.isVisible
			&& pages.page(tab)?.webView === view
			&& view.window === window
			&& !view.isHiddenOrHasHiddenAncestor
		}
		let returned = try await evidence(view)
		guard returned.load == before.load, returned.count == before.count + 1 else {
			throw Failure.timedOut("The returned page reloaded or lost its count: \(before) then \(returned)")
		}
		print("ARX_WEBKIT_PAGE_PICTURE_SMOKE returned")

		// 4. The tab's menu floats it again, and Close closes its tab.
		guard store.state.canPresentTabInPictureInPicture(tab, in: store.main.id, engine: engine)
		else { throw Failure.timedOut("The tab's menu doesn't offer Present Tab in Picture in Picture") }
		store.send(.pictureInPicture(.ui(.presentTabInPictureInPicture(tab, windowID: store.main.id))))
		_ = try await floats(tab, view: view, at: address, store: store, pages: pages)
		store.send(.pictureInPicture(.ui(.closePagePictureInPictureTab)))
		try await wait("Close did not close the floating WebKit page's tab") {
			store.pagePictureInPicture == nil
			&& store.main.sidebar.organization.tabs[id: tab] == nil
			&& pages.page(tab) == nil
			&& view.window == nil
			&& panelOnScreen() == nil
		}
		closed = true
		print("ARX_WEBKIT_PAGE_PICTURE_SMOKE closed")

		print("ARX_WEBKIT_PAGE_PICTURE_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// Waits for the tab's page to float: the same WebKit view in a visible Page PiP window, with
	/// the page's address in its header.
	private static func floats(
		_ tab: BrowserCore.Tab.ID,
		view: WKWebView,
		at address: URL,
		store: StoreOf<AppFeature>,
		pages: WebKitPages
	) async throws -> NSWindow {
		try await wait("The WebKit page did not float in Page PiP's window") {
			guard
				let current = store.pagePictureInPicture,
				current.tabID == tab,
				current.isFloating,
				let panel = panelOnScreen()
			else { return false }

			return pages.page(tab)?.webView === view
			&& view.window === panel
			&& !view.isHiddenOrHasHiddenAncestor
			&& view.bounds.width > 0
			&& current.navigation.engine == .webKit
			&& current.navigation.url?.host() == listedHost
			&& current.navigation.url?.path() == address.path()
		}
		guard let panel = panelOnScreen() else { throw Failure.timedOut("Page PiP's window went away") }
		return panel
	}

	private static func panelOnScreen() -> NSWindow? {
		NSApp.windows.first { window in
			window.identifier?.rawValue == PagePictureInPicturePanel.identifier && window.isVisible
		}
	}

	private static func evidence(_ view: WKWebView) async throws -> Evidence {
		let script = "return JSON.stringify({ load: window.arxLoad, count: window.arxCount })"
		guard
			let json = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String,
			let evidence = try? JSONDecoder().decode(Evidence.self, from: Data(json.utf8))
		else { throw Failure.timedOut("The fixture page didn't report its loads") }

		return evidence
	}

	/// The fixture page on the listed host, at the base URL's port.
	private static func address(baseURL: URL) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: page)
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw Failure.invalidFixture }

		parts.host = listedHost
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
		_ condition: () async throws -> Bool
	) async throws {
		for _ in 0 ..< 100 {
			if (try? await condition()) == true { return }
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
			case .invalidFixture: "The WebKit Page PiP fixture isn't a loopback page the WebKit list can take"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
