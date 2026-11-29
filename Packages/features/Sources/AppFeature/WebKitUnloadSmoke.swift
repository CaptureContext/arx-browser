#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-unload` phase (DEV-1361), run only when the runner sets
/// `ARX_WEBKIT_UNLOAD_SMOKE`: a WebKit page with an unsent form asks before it goes, as a Chromium
/// page does.
///
/// The phase lists `localhost` for WebKit and opens `webkit-unload.html` there in a new tab: a
/// text area filling the page, and a `beforeunload` handler that cancels while the text area holds
/// text. Then:
///
/// 1. Before anyone used the page, closing it asks nothing and runs none of its handlers.
/// 2. A click and a key, as a person's, type into the text area: the page holds typed input.
/// 3. A typed address (`webkit-unload-next.html`, listed too) asks Leave site?; Cancel keeps the
///    page where it is.
/// 4. Close Tab asks; Cancel keeps the tab. Close Tab again, Leave, and the tab and its WebKit
///    page are gone.
///
/// Quitting asks each page through the same `permitsClosing`, so it isn't run here: it would end
/// the smoke.
@MainActor
internal enum WebKitUnloadSmoke {
	internal static let page: String = "webkit-unload.html"
	internal static let nextPage: String = "webkit-unload-next.html"

	/// The listed site: the fixture's other loopback name, so the main tab's pages aren't listed.
	internal static let listedHost: String = "localhost"

	private static let title: String = "Arx WebKit unload"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let address = try Self.address(page, baseURL: baseURL)
		let next = try Self.address(nextPage, baseURL: baseURL)

		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard
			store.settings.webKitPages.opensInWebKit(address),
			store.settings.webKitPages.opensInWebKit(next)
		else { throw Failure.invalidFixture }

		// A new tab in the main window, at the listed address: it opens in WebKit.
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
		guard let page = pages.page(tab) else { throw Failure.noWebKitPage }
		print("ARX_WEBKIT_UNLOAD_SMOKE opened in WebKit")

		// 1. Nobody used the page: nothing to ask, and its handler never ran.
		guard await engine.permitsClosing(tab), window.attachedSheet == nil else {
			throw Failure.timedOut("An unused WebKit page asked before closing")
		}
		guard try await handlerRuns(page) == 0 else {
			throw Failure.timedOut("Closing an unused WebKit page ran its before-unload handler")
		}
		print("ARX_WEBKIT_UNLOAD_SMOKE unused page closes")

		// 2. A person's click and key in the text area.
		try await type(in: window)
		try await wait("Typing did not reach the page") { page.holdsTypedInput }
		guard await engine.formEdits(tab) == .typed else { throw Failure.timedOut("formEdits did not say typed") }
		print("ARX_WEBKIT_UNLOAD_SMOKE typed")

		// 3. A typed address asks; Cancel keeps the page.
		let navigating = Task { try await engine.command(tab, .navigate(next)) }
		try await answer(in: window, site: listedHost, leave: false)
		try await navigating.value
		try await Task.sleep(for: .milliseconds(300))
		guard page.webView.url?.path() == address.path(), pages.page(tab) === page else {
			throw Failure.timedOut("Cancel did not keep the page: \(String(describing: page.webView.url))")
		}
		print("ARX_WEBKIT_UNLOAD_SMOKE typed address kept")

		// 4. Close Tab asks; Cancel keeps it, Leave closes it.
		store.send(.main(.ui(.closeTab)))
		try await answer(in: window, site: listedHost, leave: false)
		try await Task.sleep(for: .milliseconds(300))
		guard store.workspace.tabs[id: tab] != nil, pages.page(tab) === page else {
			throw Failure.timedOut("Cancel did not keep the tab")
		}
		print("ARX_WEBKIT_UNLOAD_SMOKE close kept")

		store.send(.main(.ui(.closeTab)))
		try await answer(in: window, site: listedHost, leave: true)
		try await wait("Leave did not close the tab") { pages.page(tab) == nil && store.main.viewer.item.tab?.id != tab }
		print("ARX_WEBKIT_UNLOAD_SMOKE closed")

		print("ARX_WEBKIT_UNLOAD_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// How many times the page's own handler ran, read in its own world.
	private static func handlerRuns(_ page: WebKitPage) async throws -> Int {
		try await page.webView.evaluateJavaScript("window.unloadRuns || 0") as? Int ?? -1
	}

	/// Clicks the text area, which fills the page, and presses a key, as a person would.
	private static func type(in window: NSWindow) async throws {
		NSApplication.shared.activate()
		window.makeKeyAndOrderFront(nil)
		try await Task.sleep(for: .milliseconds(300))
		guard let content = window.contentView else { throw Failure.noWebKitPage }

		let point = content.convert(NSPoint(x: content.bounds.maxX - 120, y: content.bounds.midY), to: nil)
		for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
			let event = NSEvent.mouseEvent(
				with: type,
				location: point,
				modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				eventNumber: 0,
				clickCount: 1,
				pressure: type == .leftMouseDown ? 1 : 0
			)
			if let event { window.sendEvent(event) }
		}
		try await Task.sleep(for: .milliseconds(200))
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			let event = NSEvent.keyEvent(
				with: type,
				location: .zero,
				modifierFlags: [],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				characters: "a",
				charactersIgnoringModifiers: "a",
				isARepeat: false,
				keyCode: 0
			)
			if let event { window.sendEvent(event) }
		}
	}

	/// Waits for the page's question on the window, checks its texts, and answers it.
	private static func answer(
		in window: NSWindow,
		site: String,
		leave: Bool
	) async throws {
		try await wait("The WebKit page did not ask") { window.attachedSheet != nil }
		guard let sheet = window.attachedSheet, let content = sheet.contentView else {
			throw Failure.timedOut("The question has no content")
		}
		let texts = Set(views(of: NSTextField.self, in: content).map(\.stringValue))
		let expected = [
			String.localized(.appUI.webKitLeave.title),
			String.localized(.appUI.webKitLeave.siteMessage(site)),
		]
		guard expected.allSatisfy(texts.contains) else {
			throw Failure.timedOut("The question reads \(texts.sorted())")
		}
		let choice = leave ? String.localized(.appUI.webKitLeave.leave) : String.localized(.appUI.common.cancel)
		guard let button = views(of: NSButton.self, in: content).first(where: { $0.title == choice }) else {
			throw Failure.timedOut("The question has no \(choice) button")
		}
		button.performClick(nil)
		try await wait("The question did not go") { window.attachedSheet == nil }
	}

	private static func views<View: NSView>(
		of type: View.Type,
		in view: NSView
	) -> [View] {
		view.subviews.flatMap { subview in
			[subview as? View].compactMap(\.self) + views(of: type, in: subview)
		}
	}

	private static func address(
		_ page: String,
		baseURL: URL
	) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: page)
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw Failure.invalidFixture }

		parts.host = listedHost
		parts.fragment = nil
		parts.query = nil
		guard let url = parts.url, baseURL.host() != listedHost else { throw Failure.invalidFixture }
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

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit unload fixture's address isn't usable"
			case .noWebKitPage: "The fixture has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
