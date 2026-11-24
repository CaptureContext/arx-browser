#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-translate` phase (DEV-1356), run only when the runner sets
/// `ARX_WEBKIT_TRANSLATE_SMOKE`: Translate on a WebKit page, as on a Chromium one.
///
/// The phase lists `localhost` for WebKit and opens `webkit-translate.html`, a French page, there
/// in a new tab, so the router shows it in WebKit. Then:
///
/// 1. Its language is read once it loads, and the URL bar offers translation from French.
/// 2. Translate from the offer replaces the French in the WebKit page itself, the link still a
///    link to the same place, and Show Original brings the French back.
/// 3. The WebKit page's own menu offers Translate Page; choosing it translates the page again,
///    and choosing it once more shows the original.
///
/// The page is read twice each time: through the router, in the translation world, as the app
/// reads it, and in the page's own world, straight from WebKit, so a translation that only
/// reached a world apart from the page's would fail. A Mac that hasn't downloaded French and
/// English for Apple's translation, or a run with the `ARX_TRANSLATE` feature flag off, skips the
/// phase and says so: the smoke doesn't download languages. The tab is closed and the WebKit list
/// restored at the end.
@MainActor
internal enum WebKitTranslationSmoke {
	internal static let page: String = "webkit-translate.html"

	/// The listed site: the fixture's other loopback name, so the main tab's pages aren't listed.
	internal static let listedHost: String = "localhost"

	private static let title: String = "Arx WebKit traduction"

	/// What the page shows: its paragraphs' text and its link.
	private struct Reading: Decodable, Equatable {
		var text: String
		var link: String
		var href: String

		var isFrench: Bool { text.contains("Bonjour") || text.contains("Cliquez") }
	}

	private static let readScript: String = """
	const link = document.querySelector('#link');
	return { text: [...document.querySelectorAll('p')].map((p) => p.textContent).join('\\n'),
	  link: link ? link.textContent : '', href: link ? link.getAttribute('href') : '' };
	"""

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		window: NSWindow,
		baseURL: URL
	) async throws {
		guard store.translationFeatureFlag else {
			print("ARX_WEBKIT_TRANSLATE_SMOKE_SKIPPED the ARX_TRANSLATE feature flag is off")
			return
		}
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
		var closed = false
		defer { if !closed { store.send(.main(.ui(.closeTab))) } }

		// Closing asks the page first, so the tab outlives the send. The next phase reads the
		// window's tab as it starts, so the phase ends only once this one is gone.
		func close() async throws {
			closed = true
			store.send(.main(.ui(.closeTab)))
			try await wait("The WebKit tab did not close") { store.main.viewer.item.tab?.id != tab }
		}

		try await wait("The page did not open in WebKit, in the window") {
			guard pageEngines.engine(tab) == .webKit, let view = pages.page(tab)?.webView else { return false }
			return view.window === window && !view.isHiddenOrHasHiddenAncestor && view.bounds.width > 0
		}
		print("ARX_WEBKIT_TRANSLATE_SMOKE opened in WebKit")

		// 1. The offer, once the WebKit page's language is read.
		try await wait("No translation offer for the WebKit page") { store.main.translationOffers[tab] != nil }
		guard let offer = store.main.translationOffers[tab], offer.source == "fr" else {
			throw Failure.timedOut("The WebKit page's offer: \(String(describing: store.main.translationOffers[tab]))")
		}
		guard offer.phase == .available else {
			print("ARX_WEBKIT_TRANSLATE_SMOKE_SKIPPED French to English isn't downloaded on this Mac (\(offer.phase))")
			try await close()
			return
		}
		print("ARX_WEBKIT_TRANSLATE_SMOKE offered")

		let original = try await read(tab, engine: engine)
		guard original.isFrench, try await readInPage(tab, pages: pages) == original else {
			throw Failure.timedOut("The WebKit page doesn't read as French: \(original)")
		}

		// 2. Translate from the offer, then Show Original.
		store.send(.translation(.offer(tab, .translate(target: nil))))
		try await waitForTranslation(of: tab, from: original, store: store, engine: engine, pages: pages)
		print("ARX_WEBKIT_TRANSLATE_SMOKE translated")

		store.send(.translation(.offer(tab, .showOriginal)))
		try await waitForOriginal(original, of: tab, store: store, engine: engine, pages: pages)
		print("ARX_WEBKIT_TRANSLATE_SMOKE restored")

		// 3. The WebKit page's own menu: Translate Page, and again for the original.
		guard store.state.pageMenuCommands(showing: tab).contains(.translatePage) else {
			throw Failure.timedOut("The WebKit page's menu has no Translate Page")
		}
		store.send(.pageMenus(.ui(.pageMenu(tab, .translatePage))))
		try await waitForTranslation(of: tab, from: original, store: store, engine: engine, pages: pages)
		store.send(.pageMenus(.ui(.pageMenu(tab, .translatePage))))
		try await waitForOriginal(original, of: tab, store: store, engine: engine, pages: pages)
		print("ARX_WEBKIT_TRANSLATE_SMOKE page menu")
		try await close()

		print("ARX_WEBKIT_TRANSLATE_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// The page is English in both worlds, its link still the link, and the offer says so.
	private static func waitForTranslation(
		of tab: BrowserCore.Tab.ID,
		from original: Reading,
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pages: WebKitPages
	) async throws {
		do {
			try await wait("Not translated", seconds: 60) { store.main.translationOffers[tab]?.phase == .translated }
			try await waitAsync(seconds: 30) {
				guard
					let reading = try? await read(tab, engine: engine),
					let inPage = try? await readInPage(tab, pages: pages)
				else { return false }

				return !reading.isFrench && reading == inPage
					&& !reading.link.isEmpty && reading.link != original.link && reading.href == original.href
			}
		} catch {
			let reading = try? await read(tab, engine: engine)
			let notice = store.main.sidebar.message ?? "no notice"
			throw Failure.timedOut(
				"Not translated: \(String(describing: store.main.translationOffers[tab]?.phase)) (\(notice)) \(String(describing: reading))"
			)
		}
	}

	/// The French is back in both worlds.
	private static func waitForOriginal(
		_ original: Reading,
		of tab: BrowserCore.Tab.ID,
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pages: WebKitPages
	) async throws {
		do {
			try await waitAsync(seconds: 15) {
				guard
					let reading = try? await read(tab, engine: engine),
					let inPage = try? await readInPage(tab, pages: pages)
				else { return false }

				return reading == original && inPage == original
			}
		} catch {
			let reading = try? await read(tab, engine: engine)
			let translating = store.translations[tab] != nil
			let pending = store.pendingTranslationRestores.contains(tab)
			throw Failure.timedOut(
				"Not restored: translating=\(translating) pendingRestore=\(pending) \(String(describing: reading))"
			)
		}
	}

	/// The page as the app reads it: through the router, in the translation world.
	private static func read(
		_ tab: BrowserCore.Tab.ID,
		engine: BrowserEngineClient
	) async throws -> Reading {
		guard
			case let .value(json) = try await engine.evaluateTranslationScript(tab, readScript, 16 * 1024, 5000),
			let reading = try? JSONDecoder().decode(Reading.self, from: Data(json.utf8))
		else { throw Failure.unreadable }

		return reading
	}

	/// The page in its own world, straight from WebKit.
	private static func readInPage(
		_ tab: BrowserCore.Tab.ID,
		pages: WebKitPages
	) async throws -> Reading {
		guard let view = pages.page(tab)?.webView else { throw Failure.unreadable }

		let value = try await view.callAsyncJavaScript(
			"return JSON.stringify((() => { \(readScript) })());",
			arguments: [:],
			in: nil,
			contentWorld: .page
		)
		guard
			let json = value as? String,
			let reading = try? JSONDecoder().decode(Reading.self, from: Data(json.utf8))
		else { throw Failure.unreadable }

		return reading
	}

	/// The fixture page on the listed host, at the base URL's port.
	private static func address(baseURL: URL) throws -> URL {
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

	private static func waitAsync(
		seconds: Int,
		_ condition: () async -> Bool
	) async throws {
		let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
		while !(await condition()) {
			guard ContinuousClock.now < deadline else { throw CancellationError() }
			try await Task.sleep(for: .milliseconds(100))
		}
	}

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case unreadable
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit translation fixture isn't a loopback page on a listed host"
			case .unreadable: "The WebKit page couldn't be read"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
