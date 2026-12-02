#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import ChromiumBrowserEngine
import Foundation
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `key-beep` phase (the Netflix Space beep issue, #5), run only when the
/// runner sets `ARX_KEY_BEEP_SMOKE`: a typed key a page leaves unhandled doesn't go on up AppKit's
/// responder chain, where nothing takes it and AppKit beeps.
///
/// The fixture, `key-beep.html`, is a player that can't scroll and toggles on Space's `keyup`, with
/// `preventDefault` only there, as Netflix's does: its `keydown` is left unhandled. The page counts
/// its `keydown`s and toggles in its title.
///
/// The phase puts a recorder right after the page's view in the responder chain, where an
/// unhandled key would go next, and presses keys on the app's queue, as the keyboard does:
/// 1. WebKit (`localhost`, listed for WebKit as Netflix is): Space toggles the player and a letter
///    reaches the page; neither reaches the recorder. Return, which the page leaves too, still
///    does: keys that aren't typed text go on as before.
/// 2. Chromium (`127.0.0.1`): Space and a letter reach the page, and neither reaches the recorder.
@MainActor
internal enum KeyBeepSmoke {
	internal static let page: String = "key-beep.html"
	internal static let marker: String = "ARX_KEY_BEEP_SMOKE"

	/// The listed site: the fixture's other loopback name.
	internal static let listedHost: String = "localhost"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: ChromiumBrowserEngine,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow,
		baseURL: URL
	) async throws {
		let originalTab = store.main.viewer.item.tab?.id
		defer {
			if let originalTab { store.send(.main(.sidebar(.ui(.sidebar(.select(.tab(originalTab.rawValue))))))) }
		}

		// 1. WebKit.
		let address = try Self.address(baseURL: baseURL, host: listedHost)
		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address)
		else { throw HandCheckSmoke.Failure("localhost isn't listed for WebKit") }

		let webKitTab = try await OvernightHandCheck.openTab(address, title: title(downs: 0, toggles: 0), store: store)
		defer { close(webKitTab, store: store) }
		try await HandCheckSmoke.wait("the fixture opens in WebKit") {
			pageEngines.engine(webKitTab) == .webKit && pages.page(webKitTab)?.webView.window === window
		}
		guard let view = pages.page(webKitTab)?.webView else { throw HandCheckSmoke.Failure("the tab has no WebKit page") }
		try await OvernightHandCheck.makeKey(window)
		try await HandCheckSmoke.wait("the WebKit page has the keyboard", context: { HandCheckSmoke.responder(in: window) }) {
			if window.firstResponder !== view { window.makeFirstResponder(view) }
			return window.firstResponder === view
		}
		print("\(marker) opened in WebKit")

		try await withRecorder(after: view) { recorder in
			try await press(.space, expecting: title(downs: 1, toggles: 1), store: store, window: window)
			try await press(.letter, expecting: title(downs: 2, toggles: 1), store: store, window: window)
			guard recorder.keys.isEmpty else {
				throw HandCheckSmoke.Failure("WebKit passed typed keys up the responder chain: \(recorder.keys)")
			}
			print("\(marker) WebKit kept Space and a letter")

			try await press(.return, expecting: title(downs: 3, toggles: 1), store: store, window: window)
			try await HandCheckSmoke.wait("Return goes on up the chain", context: { "keys=\(recorder.keys)" }) {
				recorder.keys == [Key.return.code]
			}
			print("\(marker) WebKit passed Return on")
		}
		close(webKitTab, store: store)

		// 2. Chromium.
		let chromiumAddress = try Self.address(baseURL: baseURL, host: nil)
		let chromiumTab = try await OvernightHandCheck.openTab(chromiumAddress, title: title(downs: 0, toggles: 0), store: store)
		defer { close(chromiumTab, store: store) }
		guard pageEngines.engine(chromiumTab) == .chromium else { throw HandCheckSmoke.Failure("the fixture isn't in Chromium") }
		try await OvernightHandCheck.makeKey(window)
		engine.surface.focus(chromiumTab)
		try await HandCheckSmoke.wait("the Chromium page has the keyboard", context: { HandCheckSmoke.responder(in: window) }) {
			OvernightHandCheck.pageHasFocus(chromiumTab, engine: engine, window: window)
		}
		guard let responder = window.firstResponder as? NSView else { throw HandCheckSmoke.Failure("no page view has focus") }
		print("\(marker) opened in Chromium")

		try await withRecorder(after: responder) { recorder in
			try await press(.space, expecting: title(downs: 1, toggles: 1), store: store, window: window)
			try await press(.letter, expecting: title(downs: 2, toggles: 1), store: store, window: window)
			guard recorder.keys.isEmpty else {
				throw HandCheckSmoke.Failure("Chromium passed typed keys up the responder chain: \(recorder.keys)")
			}
			print("\(marker) Chromium kept Space and a letter")
		}

		print("\(marker)_SUCCESS")
		fflush(stdout)
	}

	// MARK: - Keys

	private enum Key {
		case space
		case letter
		case `return`

		var characters: String {
			switch self {
			case .space: " "
			case .letter: "k"
			case .return: "\r"
			}
		}

		var code: UInt16 {
			switch self {
			case .space: 49
			case .letter: 40
			case .return: 36
			}
		}
	}

	/// What the fixture's title says after its `keydown`s and toggles.
	private static func title(downs: Int, toggles: Int) -> String {
		"Arx Key Beep:downs=\(downs):toggles=\(toggles)"
	}

	/// Presses the key on the app's queue, waits for the page's title, then gives an unhandled
	/// `keydown` time to come back from the page.
	private static func press(
		_ key: Key,
		expecting title: String,
		store: StoreOf<AppFeature>,
		window: NSWindow
	) async throws {
		try HandCheckSmoke.key(key.characters, code: key.code, throughApp: true, in: window)
		try await HandCheckSmoke.wait("the page counts \(key)", context: { store.main.viewer.item.navigation.title }) {
			store.main.viewer.item.navigation.title == title
		}
		try await Task.sleep(for: .milliseconds(500))
	}

	// MARK: - Responder chain

	/// Where an unhandled key goes after the page's view: the chain that ends in AppKit's beep.
	private final class ChainRecorder: NSResponder {
		var keys: [UInt16] = []

		override func keyDown(with event: NSEvent) {
			keys.append(event.keyCode)
		}
	}

	private static func withRecorder(
		after view: NSView,
		_ body: (ChainRecorder) async throws -> Void
	) async throws {
		let recorder = ChainRecorder()
		let next = view.nextResponder
		recorder.nextResponder = next
		view.nextResponder = recorder
		defer { if view.nextResponder === recorder { view.nextResponder = next } }
		try await body(recorder)
	}

	// MARK: - Fixture

	/// The fixture's address, on `host` when given: the loopback name the WebKit list takes.
	private static func address(baseURL: URL, host: String?) throws -> URL {
		let address = OvernightHandCheck.fixture(page, baseURL: baseURL)
		guard let host else { return address }
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw HandCheckSmoke.Failure("the fixture's address isn't valid") }

		parts.host = host
		guard let url = parts.url else { throw HandCheckSmoke.Failure("the fixture's address isn't valid") }
		return url
	}

	private static func close(
		_ tab: BrowserCore.Tab.ID,
		store: StoreOf<AppFeature>
	) {
		guard store.main.sidebar.organization.tabs[id: tab] != nil else { return }
		store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.rawValue)))))))
	}
}
#endif
