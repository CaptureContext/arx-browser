#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-media` phase (DEV-1366), run only when the runner sets
/// `ARX_WEBKIT_MEDIA_SMOKE`: a WebKit page's media is among Arx's media sources, as a Chromium
/// page's media session is, so the sidebar's player and the Media list show it.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, which builds a muted
/// clip and names it through the Media Session. Then:
///
/// 1. Played from the page's own script, the clip shows among the media sources, playing, with its
///    Media Session title, and in the window's player list (the sidebar's stack and the Media list
///    read it).
/// 2. Pause and Play through the media controls reach the page.
/// 3. The page's unlisted `127.0.0.1` address moves the tab back to Chromium, and the source goes.
@MainActor
internal enum WebKitMediaSmoke {
	internal static let page: String = "webkit-media.html"
	internal static let listedHost: String = "localhost"
	internal static let title: String = "Arx WebKit clip"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		baseURL: URL
	) async throws {
		guard let tab = store.main.viewer.item.tab else { throw Failure.invalidFixture }

		let address = try Self.address(on: listedHost, baseURL: baseURL)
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
				pages.page(tab.id) != nil,
				let navigation = engine.snapshot(tab.id)?.navigation
			else { return false }

			return !navigation.isLoading && navigation.url?.host() == listedHost
		}
		guard let webView = pages.page(tab.id)?.webView else { throw Failure.noWebKitPage }
		print("ARX_WEBKIT_MEDIA_SMOKE in WebKit")

		// 1. Played by the page, it's a media source with its title, and in the player list.
		_ = try await webView.evaluateJavaScript("document.getElementById('clip').play().catch(() => {}); true")
		func source() -> BrowserMediaSource? {
			store.media.visibleSources.first { $0.id.tabID == tab.id }
		}
		try await wait("The WebKit page's clip never showed among the media sources", describe: { describe(source()) }) {
			source()?.playback == .playing && source()?.title == title
		}
		guard store.state.mediaStack(of: tab.profileID).contains(where: { $0.id.tabID == tab.id }) else {
			throw Failure.timedOut("The clip isn't in the window's player list")
		}
		print("ARX_WEBKIT_MEDIA_SMOKE listed")

		// 2. The media controls reach the page.
		guard let playing = source() else { throw Failure.timedOut("The clip's source went away") }
		store.send(.media(.ui(.perform(playing.id, .pause))))
		try await wait("Pause didn't reach the WebKit page", describe: { describe(source()) }) {
			source()?.playback == .paused
		}
		guard let paused = source() else { throw Failure.timedOut("The clip's source went away when paused") }
		store.send(.media(.ui(.perform(paused.id, .play))))
		try await wait("Play didn't reach the WebKit page", describe: { describe(source()) }) {
			source()?.playback == .playing
		}
		print("ARX_WEBKIT_MEDIA_SMOKE paused and played")

		// 3. Back in Chromium, so later phases see their own engine; the page's media goes with it.
		let unlisted = try Self.address(on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		try await wait("The WebKit page's media outlived the page", describe: { describe(source()) }) {
			source() == nil
		}
		print("ARX_WEBKIT_MEDIA_SMOKE gone with the page")
		print("ARX_WEBKIT_MEDIA_SMOKE_SUCCESS")
		fflush(stdout)
	}

	private static func describe(_ source: BrowserMediaSource?) -> String {
		guard let source else { return "no source" }
		return "\(source.playback) \"\(source.title)\" actions \(source.actions)"
	}

	/// The fixture page on `host`, at the base URL's port.
	private static func address(
		on host: String,
		baseURL: URL
	) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: page)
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
		describe: () -> String = { "" },
		_ condition: () -> Bool
	) async throws {
		for _ in 0 ..< 200 {
			if condition() { return }
			try await Task.sleep(for: .milliseconds(100))
		}
		let detail = describe()
		throw Failure.timedOut(detail.isEmpty ? message : "\(message): \(detail)")
	}

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit media fixture isn't a loopback tab with a listable page"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
