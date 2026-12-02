#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import MainFeature
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-full-screen` phase (#3, #4), run only when the runner sets
/// `ARX_WEBKIT_FULL_SCREEN_SMOKE`: a WebKit page's HTML full screen fills the tab's own window, as
/// a Chromium page's does, and the page is back in its tab afterwards.
///
/// The phase lists `localhost` for WebKit and opens the fixture there in a new tab of the main
/// window, so the router shows it in WebKit, as Netflix is. The page's Start button asks for full
/// screen on its player, and counts its loads, so a reload shows.
///
/// 1. A trusted click on Start: the store's page full screen is the tab's, the main window goes
///    into macOS full screen, the same web view fills it, the player fills the page, and no other
///    window opens (WebKit's own full-screen window was the black window of #3).
/// 2. Escape leaves: the window is back at its frame, out of macOS full screen, and the same web
///    view shows in the tab, not reloaded (the empty tab of #4).
/// 3. The page's own `document.exitFullscreen()` does the same.
/// 4. Another tab while in full screen ends it; back on the tab, the page shows again.
/// 5. Closing the tab while in full screen ends it, and the window leaves macOS full screen.
///
/// The WebKit list is restored, and the window shows the tab it showed before.
@MainActor
internal enum WebKitFullScreenSmoke {
	internal static let page: String = "webkit-full-screen.html"
	internal static let title: String = "WebKit Full Screen"

	/// The listed site: the fixture's other loopback name.
	internal static let listedHost: String = "localhost"

	private struct Evidence: Decodable, Equatable {
		var load: String
		var element: String?
		var filled: Bool
	}

	internal static func run(
		store: StoreOf<AppFeature>,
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
		guard
			store.settings.webKitPages.opensInWebKit(address),
			!window.styleMask.contains(.fullScreen)
		else { throw Failure.invalidFixture }

		let originalTab = store.main.viewer.item.tab?.id
		let frame = window.frame
		let windowsBefore = visibleWindows()

		let tab = try await openFixture(at: address, store: store, pageEngines: pageEngines, pages: pages, window: window)
		var closed = false
		defer {
			if store.pageFullScreen != nil { store.send(.ui(.exitPageFullScreen)) }
			if !closed, store.main.viewer.item.tab?.id == tab { store.send(.main(.ui(.closeTab))) }
			if let originalTab { store.send(.main(.sidebar(.ui(.sidebar(.select(.tab(originalTab.rawValue))))))) }
		}
		guard let view = pages.page(tab)?.webView else { throw Failure.noWebKitPage }
		let before = try await evidence(view)
		print("ARX_WEBKIT_FULL_SCREEN_SMOKE opened in WebKit")

		// 1. Start fills the window, with the same view and no window of WebKit's own.
		try await enter(tab, view: view, window: window, windowsBefore: windowsBefore, store: store, pages: pages)
		print("ARX_WEBKIT_FULL_SCREEN_SMOKE filled the window")

		// 2. Escape: back in the tab, not reloaded.
		try pressEscape(in: window)
		try await leaves(tab, view: view, load: before.load, frame: frame, window: window, store: store, pages: pages)
		print("ARX_WEBKIT_FULL_SCREEN_SMOKE escape returned the page")

		// 3. The page's own exit.
		try await enter(tab, view: view, window: window, windowsBefore: windowsBefore, store: store, pages: pages)
		_ = try await view.callAsyncJavaScript(
			"await document.exitFullscreen(); return true;",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		try await leaves(tab, view: view, load: before.load, frame: frame, window: window, store: store, pages: pages)
		print("ARX_WEBKIT_FULL_SCREEN_SMOKE page exit returned the page")

		// 4. Another tab ends it; the page is in its tab again afterwards.
		if let originalTab {
			try await enter(tab, view: view, window: window, windowsBefore: windowsBefore, store: store, pages: pages)
			store.send(.main(.sidebar(.ui(.sidebar(.select(.tab(originalTab.rawValue)))))))
			try await wait("Another tab did not end the WebKit page's full screen") {
				store.pageFullScreen == nil && !window.styleMask.contains(.fullScreen) && window.frame == frame
			}
			store.send(.main(.sidebar(.ui(.sidebar(.select(.tab(tab.rawValue)))))))
			try await leaves(tab, view: view, load: before.load, frame: frame, window: window, store: store, pages: pages)
			print("ARX_WEBKIT_FULL_SCREEN_SMOKE another tab returned the page")
		}

		// 5. Closing the tab ends it.
		try await enter(tab, view: view, window: window, windowsBefore: windowsBefore, store: store, pages: pages)
		store.send(.main(.ui(.closeTab)))
		closed = true
		try await wait("Closing the tab did not end the WebKit page's full screen") {
			store.pageFullScreen == nil
			&& pages.page(tab) == nil
			&& !window.styleMask.contains(.fullScreen)
			&& window.frame == frame
		}
		print("ARX_WEBKIT_FULL_SCREEN_SMOKE closing the tab ended it")

		print("ARX_WEBKIT_FULL_SCREEN_SMOKE_SUCCESS")
		fflush(stdout)
	}

	private static func openFixture(
		at address: URL,
		store: StoreOf<AppFeature>,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow
	) async throws -> BrowserCore.Tab.ID {
		NSApp.activate(ignoringOtherApps: true)
		window.makeKeyAndOrderFront(nil)
		store.send(.main(.ui(.openCommand(.newTab))))
		try await wait("The command bar did not open") { store.main.commandBar.isPresented }
		store.send(.main(.commandBar(.ui(.queryChanged(address.absoluteString)))))
		store.send(.main(.commandBar(.ui(.selected("destination")))))
		try await wait("The page did not load") {
			store.main.viewer.item.navigation.title == title && !store.main.viewer.item.navigation.isLoading
		}
		guard let tab = store.main.viewer.item.tab?.id else { throw Failure.timedOut("The page has no tab") }

		try await wait("The page did not open in WebKit, in the window") {
			guard pageEngines.engine(tab) == .webKit, let view = pages.page(tab)?.webView else { return false }
			return view.window === window && !view.isHiddenOrHasHiddenAncestor && view.bounds.width > 0
		}
		return tab
	}

	/// A trusted click on Start, then the page fills the window: the store's full screen is the
	/// tab's, the window is in macOS full screen on its screen's frame, the same view fills it, the
	/// player fills the page, and Arx shows no window it didn't before.
	private static func enter(
		_ tab: BrowserCore.Tab.ID,
		view: WKWebView,
		window: NSWindow,
		windowsBefore: Set<ObjectIdentifier>,
		store: StoreOf<AppFeature>,
		pages: WebKitPages
	) async throws {
		try await clickStart(in: view, window: window)
		try await wait("The WebKit page did not fill its window", seconds: 25) {
			guard
				store.pageFullScreen?.tabID == tab,
				store.pageFullScreen?.windowID == store.main.id,
				window.styleMask.contains(.fullScreen),
				let screen = window.screen,
				window.frame == screen.frame,
				pages.page(tab)?.webView === view,
				view.window === window,
				view.fullscreenState == .notInFullscreen,
				!view.isHiddenOrHasHiddenAncestor
			else { return false }

			let filled = view.convert(view.bounds, to: nil)
			return abs(filled.width - window.frame.width) <= 1 && abs(filled.height - window.frame.height) <= 1
		}
		try await waitAsync("The player did not fill the page") {
			let evidence = try await evidence(view)
			return evidence.element == "player" && evidence.filled
		}
		let extra = visibleWindows().subtracting(windowsBefore).subtracting([ObjectIdentifier(window)])
		guard extra.isEmpty else {
			throw Failure.timedOut("Full screen opened \(extra.count) window(s) of its own")
		}
	}

	/// The page left: the store and the window are out of full screen, the window at its frame,
	/// and the same view shows in the tab without reloading.
	private static func leaves(
		_ tab: BrowserCore.Tab.ID,
		view: WKWebView,
		load: String,
		frame: NSRect,
		window: NSWindow,
		store: StoreOf<AppFeature>,
		pages: WebKitPages
	) async throws {
		try await wait("The WebKit page did not leave full screen", seconds: 25) {
			store.pageFullScreen == nil
			&& !window.styleMask.contains(.fullScreen)
			&& window.frame == frame
		}
		try await wait("The WebKit page is not back in its tab") {
			store.main.viewer.item.tab?.id == tab
			&& pages.page(tab)?.webView === view
			&& view.window === window
			&& view.superview != nil
			&& !view.isHiddenOrHasHiddenAncestor
			&& view.visibleRect.width > 0
			&& view.visibleRect.height > 0
		}
		try await waitAsync("The page is still in full screen, or reloaded") {
			let evidence = try await evidence(view)
			return evidence.element == nil && evidence.load == load
		}
	}

	/// A trusted click on the fixture's Start button, which the page asks to put its player in
	/// full screen; clicked again until the page counts one.
	private static func clickStart(
		in view: WKWebView,
		window: NSWindow
	) async throws {
		let before = try await requests(view)
		for _ in 1...5 {
			let rect = try await startRect(view)
			let point = NSPoint(x: rect.midX, y: view.isFlipped ? rect.midY : view.bounds.height - rect.midY)
			try post([.leftMouseDown, .leftMouseUp], in: window) { type, timestamp, index in
				NSEvent.mouseEvent(
					with: type,
					location: view.convert(point, to: nil),
					modifierFlags: [],
					timestamp: timestamp,
					windowNumber: window.windowNumber,
					context: nil,
					eventNumber: index + 1,
					clickCount: 1,
					pressure: type == .leftMouseDown ? 1 : 0
				)
			}
			for _ in 0 ..< 20 {
				if try await requests(view) > before { return }
				try await Task.sleep(for: .milliseconds(100))
			}
		}
		throw Failure.timedOut("The page counted none of five clicks on Start")
	}

	private static func startRect(_ view: WKWebView) async throws -> NSRect {
		let script = """
		const box = document.getElementById('start').getBoundingClientRect();
		return [box.x, box.y, box.width, box.height];
		"""
		guard
			let values = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? [NSNumber],
			values.count == 4
		else { throw Failure.invalidFixture }

		let zoom = view.pageZoom * view.magnification
		return NSRect(
			x: values[0].doubleValue * zoom,
			y: values[1].doubleValue * zoom,
			width: values[2].doubleValue * zoom,
			height: values[3].doubleValue * zoom
		)
	}

	private static func requests(_ view: WKWebView) async throws -> Int {
		let value = try await view.callAsyncJavaScript(
			"return window.arxRequests || 0;",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		return (value as? NSNumber)?.intValue ?? 0
	}

	private static func evidence(_ view: WKWebView) async throws -> Evidence {
		let script = """
		const player = document.getElementById('player');
		const box = player.getBoundingClientRect();
		return JSON.stringify({
			load: window.arxLoad,
			element: document.fullscreenElement ? document.fullscreenElement.id : null,
			filled: Math.abs(box.width - window.innerWidth) <= 1 && Math.abs(box.height - window.innerHeight) <= 1
		});
		"""
		guard
			let json = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String,
			let evidence = try? JSONDecoder().decode(Evidence.self, from: Data(json.utf8))
		else { throw Failure.timedOut("The fixture page didn't report its state") }

		return evidence
	}

	private static func visibleWindows() -> Set<ObjectIdentifier> {
		Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
	}

	private static func pressEscape(in window: NSWindow) throws {
		try post([.keyDown, .keyUp], in: window) { type, timestamp, _ in
			NSEvent.keyEvent(
				with: type,
				location: .zero,
				modifierFlags: [],
				timestamp: timestamp,
				windowNumber: window.windowNumber,
				context: nil,
				characters: "\u{1B}",
				charactersIgnoringModifiers: "\u{1B}",
				isARepeat: false,
				keyCode: 53
			)
		}
	}

	private static func post(
		_ types: [NSEvent.EventType],
		in window: NSWindow,
		event: (NSEvent.EventType, TimeInterval, Int) -> NSEvent?
	) throws {
		let timestamp = ProcessInfo.processInfo.systemUptime
		for (index, type) in types.enumerated() {
			guard let event = event(type, timestamp + Double(index) * 0.001, index)
			else { throw Failure.invalidFixture }

			window.sendEvent(event)
		}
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
		seconds: Int = 20,
		_ condition: () -> Bool
	) async throws {
		for _ in 0 ..< seconds * 10 {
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
			case .invalidFixture: "The WebKit full-screen fixture isn't a loopback page the WebKit list can take"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
