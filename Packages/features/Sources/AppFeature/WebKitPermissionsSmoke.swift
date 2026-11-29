#if DEBUG
import AppKit
import AVFoundation
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-permissions` phase (DEV-1362), run only when the runner sets
/// `ARX_WEBKIT_PERMISSIONS_SMOKE`: a WebKit page's microphone request and pop-ups follow the
/// profile's site settings, and a site set to ask shows Arx's own prompt.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, so the router moves the
/// tab to WebKit. Then:
///
/// 1. The page asks for the microphone. Arx's prompt shows on the window for the tab, naming the
///    microphone and the fixture's origin; Block answers it, the page hears `NotAllowedError`, and
///    the site's microphone setting is Block.
/// 2. Asked again, the page is refused at once, with no prompt.
/// 3. With the site's pop-ups blocked, a window the page opens a while after the phase's script
///    ran (no click) opens no tab; with them allowed, it opens one.
///
/// Nothing is ever granted, so macOS never asks for the microphone. The site's settings are
/// removed, the tab goes back to Chromium and the WebKit list is restored.
@MainActor
internal enum WebKitPermissionsSmoke {
	internal static let page: String = "webkit-permissions.html"
	internal static let popup: String = "webkit-permissions-popup.html"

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

		let address = try fixtureAddress(page, on: listedHost, baseURL: baseURL)
		guard let origin = SiteSettings.origin(address.absoluteString) else { throw Failure.invalidFixture }

		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

		let profile = tab.profileID
		func set(
			_ permission: SitePermission,
			_ setting: SitePermissionSetting?
		) async throws {
			_ = try await engine.changeSiteSettings(profile, .setPermission(origin: origin, permission, setting))
		}
		try await set(.microphone, .ask)
		try await set(.popups, .block)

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
		guard let webView = pages.page(tab.id)?.webView else { throw Failure.noWebKitPage }
		print("ARX_WEBKIT_PERMISSIONS_SMOKE in WebKit")

		// WebKit asks the system for the microphone before it asks Arx, and an unattended run can't
		// answer the system's dialog: the request would wait on it, and Arx would see nothing.
		let system = AVCaptureDevice.authorizationStatus(for: .audio)
		guard system == .authorized else {
			throw Failure.timedOut(
				"Arx Dev has no system microphone permission (status \(system.rawValue)), which WebKit asks for "
				+ "before Arx's prompt. Allow it once in System Settings › Privacy & Security › Microphone"
			)
		}

		// 1. Arx's prompt, answered Block.
		_ = try await webView.evaluateJavaScript("window.askMicrophone(); true")
		do {
			try await wait("The microphone request showed no prompt") {
				store.pagePermissionPrompts.contains { $0.tabID == tab.id && $0.isRevealed }
			}
		} catch {
			// The fixture titles the page with the request's error, so a refusal WebKit made before
			// asking Arx (the system's own microphone permission, say) reads apart from a lost prompt.
			let prompts = store.pagePermissionPrompts.filter { $0.tabID == tab.id }.map(\.isRevealed)
			throw Failure.timedOut("The microphone request showed no prompt: page title \(webView.title ?? "none"), prompts revealed \(prompts)")
		}
		guard let prompt = store.pagePermissionPrompts.first(where: { $0.tabID == tab.id }) else {
			throw Failure.timedOut("The prompt went away")
		}
		guard prompt.request.permissions == [.microphone], prompt.request.site.contains("\(listedHost):") else {
			throw Failure.timedOut("The prompt named \(prompt.request.permissions) for \(prompt.request.site)")
		}

		// The card arms its buttons a moment after it shows.
		try await Task.sleep(for: .milliseconds(600))
		store.send(.pagePermissionPrompts(.element(id: prompt.id, action: .ui(.block))))
		try await waitForTitle("NotAllowedError", in: webView, "The blocked request didn't reach the page")
		let blocked = try await engine.siteSettings(profile).rule(for: .microphone, origin: origin)?.setting
		guard blocked == .block else {
			throw Failure.timedOut("Block wasn't remembered: the site's microphone is \(blocked.map(\.rawValue) ?? "default")")
		}
		print("ARX_WEBKIT_PERMISSIONS_SMOKE blocked")

		// 2. Refused at once.
		_ = try await webView.evaluateJavaScript("document.title = 'asking'; window.askMicrophone(); true")
		try await waitForTitle("NotAllowedError", in: webView, "The blocked site was asked again")
		guard !store.pagePermissionPrompts.contains(where: { $0.tabID == tab.id }) else {
			throw Failure.timedOut("A blocked site showed a prompt")
		}
		print("ARX_WEBKIT_PERMISSIONS_SMOKE refused without a prompt")

		// 3. Pop-ups: a window opened a while after the script ran isn't the person's.
		let popupAddress = try fixtureAddress(popup, on: listedHost, baseURL: baseURL)
		func popupTabs() -> Int {
			store.workspace.tabs.filter { $0.restoration.url.path() == popupAddress.path() }.count
		}
		let before = popupTabs()
		_ = try await webView.evaluateJavaScript("window.openLater(); true")
		try await Task.sleep(for: .seconds(3))
		guard popupTabs() == before else { throw Failure.timedOut("A blocked site opened a pop-up") }
		print("ARX_WEBKIT_PERMISSIONS_SMOKE pop-up blocked")

		try await set(.popups, .allow)
		try await wait("Allowing pop-ups didn't reach the page") {
			webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically
		}
		_ = try await webView.evaluateJavaScript("window.openLater(); true")
		try await wait("An allowed site's pop-up opened no tab") { popupTabs() > before }
		print("ARX_WEBKIT_PERMISSIONS_SMOKE pop-up allowed")

		// Back as it was: no site settings, the popup's tab closed, the tab in Chromium.
		try await set(.microphone, nil)
		try await set(.popups, nil)
		// The pop-up's tab is the one shown when it took the window.
		if store.main.viewer.item.tab.map({ $0.restoration.url.path() == popupAddress.path() }) == true {
			store.send(.main(.ui(.closeTab)))
		}
		let unlisted = try fixtureAddress(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_PERMISSIONS_SMOKE_SUCCESS")
		fflush(stdout)
	}

	private static func waitForTitle(
		_ title: String,
		in webView: WKWebView,
		_ message: String
	) async throws {
		try await wait(message) { webView.title == title }
	}

	/// The fixture's `file` on `host`, at the base URL's port.
	internal static func fixtureAddress(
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

	internal static func wait(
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
			case .invalidFixture: "The WebKit permissions fixture isn't a loopback tab with a listable page"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}
#endif
