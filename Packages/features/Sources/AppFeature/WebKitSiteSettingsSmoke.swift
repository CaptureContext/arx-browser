#if DEBUG
import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-site-settings` phase (DEV-1374), run only when the runner sets
/// `ARX_WEBKIT_SITE_SETTINGS_SMOKE`: a WebKit page's location, notifications and clipboard reads
/// follow the profile's site settings, and a site set to ask shows Arx's own prompt.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, so the router moves the
/// tab to WebKit. Core Location is replaced by a fixed position, Notification Center by a recorder
/// and the clipboard by a pasteboard of the phase's own, so nothing depends on what macOS lets Arx
/// Dev do or on what the person copied. Then:
///
/// 1. Location, set to ask: the page asks for its position; Arx's prompt names location and the
///    fixture's origin; Allow answers it, the page gets the fixed position, and the site's
///    location setting is Allow.
/// 2. Notifications, blocked: `Notification.requestPermission()` answers `denied` with no prompt.
///    Allowed in the site settings, the page's `Notification.permission` turns `granted`, its
///    notification is posted with the site under its title, and a click on it fires the page's
///    `click` and shows the tab.
/// 3. Clipboard, set to ask: `readText()` shows Arx's prompt naming the clipboard; Block answers it,
///    the page hears `NotAllowedError` and the setting is Block; read again, it's refused with no
///    prompt.
///
/// The site's settings are removed, the replacements put back, the tab goes back to Chromium and
/// the WebKit list is restored.
@MainActor
internal enum WebKitSiteSettingsSmoke {
	internal static let page: String = "webkit-site-settings.html"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		siteAccess: WebKitSiteAccess,
		window: NSWindow,
		baseURL: URL
	) async throws {
		guard let tab = store.main.viewer.item.tab else { throw Failure.invalidFixture }

		let listedHost = WebKitPermissionsSmoke.listedHost
		let address = try WebKitPermissionsSmoke.fixtureAddress(page, on: listedHost, baseURL: baseURL)
		guard let origin = SiteSettings.origin(address.absoluteString) else { throw Failure.invalidFixture }

		let saved = store.settings.webKitPages
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

		// Nothing here asks macOS: a fixed position, a recorder for Notification Center.
		let location = siteAccess.location
		let post = siteAccess.notifications.post
		var posted: [WebKitNotifications.Content] = []
		siteAccess.location = .fixed(.init(latitude: 50.45, longitude: 30.52, accuracy: 20))
		siteAccess.notifications.post = { content in
			posted.append(content)
			return true
		}
		defer {
			siteAccess.location = location
			siteAccess.notifications.post = post
		}

		let profile = tab.profileID
		func set(
			_ permission: SitePermission,
			_ setting: SitePermissionSetting?
		) async throws {
			_ = try await engine.changeSiteSettings(profile, .setPermission(origin: origin, permission, setting))
		}
		func setting(_ permission: SitePermission) async throws -> SitePermissionSetting? {
			try await engine.siteSettings(profile).rule(for: permission, origin: origin)?.setting
		}
		try await set(.location, .ask)
		try await set(.notifications, .block)
		try await set(.clipboard, .ask)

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
		guard let page = pages.page(tab.id) else { throw Failure.noWebKitPage }
		let webView = page.webView
		let pasteboard = NSPasteboard(name: .init("arx-webkit-site-settings-smoke-\(UUID().uuidString)"))
		defer { pasteboard.releaseGlobally() }
		page.pasteboard = pasteboard
		print("ARX_WEBKIT_SITE_SETTINGS_SMOKE in WebKit")

		// 1. Location: Arx's prompt, answered Allow.
		_ = try await webView.evaluateJavaScript("window.locate(); true")
		let locationPrompt = try await prompt(for: tab.id, store: store, webView: webView, "The location request showed no prompt")
		guard locationPrompt.request.permissions == [.location], locationPrompt.request.site.contains("\(listedHost):") else {
			throw Failure.timedOut("The prompt named \(locationPrompt.request.permissions) for \(locationPrompt.request.site)")
		}
		try await Task.sleep(for: .milliseconds(600))
		store.send(.pagePermissionPrompts(.element(id: locationPrompt.id, action: .ui(.allow))))
		try await waitForTitle("located 50.45,30.52", in: webView, "The allowed location didn't reach the page")
		guard try await setting(.location) == .allow else { throw Failure.timedOut("Allow wasn't remembered for location") }
		print("ARX_WEBKIT_SITE_SETTINGS_SMOKE location allowed")

		// 2. Notifications: blocked without a prompt, then allowed in the settings.
		_ = try await webView.evaluateJavaScript("window.askNotifications(); true")
		try await waitForTitle("notifications denied", in: webView, "The blocked site's request wasn't denied")
		guard !store.pagePermissionPrompts.contains(where: { $0.tabID == tab.id }) else {
			throw Failure.timedOut("A blocked site showed a notifications prompt")
		}
		try await set(.notifications, .allow)
		try await wait("Allowing notifications didn't reach Notification.permission") {
			webView.title == "notifications granted"
		}
		_ = try await webView.evaluateJavaScript("window.notify(); true")
		try await waitForTitle("notification shown", in: webView, "The allowed site's notification didn't show")
		guard let notification = posted.first, notification.title == "WebKit site settings", notification.subtitle.hasPrefix(listedHost) else {
			throw Failure.timedOut("The notification posted was \(posted)")
		}
		siteAccess.notifications.clicked(notification.identifier)
		try await waitForTitle("notification clicked", in: webView, "The click didn't reach the page")
		try await wait("The click didn't show the tab") { store.main.viewer.item.tab?.id == tab.id }
		print("ARX_WEBKIT_SITE_SETTINGS_SMOKE notification shown and clicked")

		// 3. Clipboard: Arx's prompt, answered Block, then refused at once.
		pasteboard.clearContents()
		pasteboard.setString("copied in the smoke", forType: .string)
		_ = try await webView.evaluateJavaScript("window.paste(); true")
		let clipboardPrompt = try await prompt(for: tab.id, store: store, webView: webView, "The clipboard read showed no prompt")
		guard clipboardPrompt.request.permissions == [.clipboard] else {
			throw Failure.timedOut("The prompt named \(clipboardPrompt.request.permissions)")
		}
		try await Task.sleep(for: .milliseconds(600))
		store.send(.pagePermissionPrompts(.element(id: clipboardPrompt.id, action: .ui(.block))))
		try await waitForTitle("NotAllowedError", in: webView, "The blocked read didn't reach the page")
		guard try await setting(.clipboard) == .block else { throw Failure.timedOut("Block wasn't remembered for the clipboard") }
		_ = try await webView.evaluateJavaScript("document.title = 'reading'; window.paste(); true")
		try await waitForTitle("NotAllowedError", in: webView, "The blocked site read the clipboard")
		guard !store.pagePermissionPrompts.contains(where: { $0.tabID == tab.id }) else {
			throw Failure.timedOut("A blocked site showed a clipboard prompt")
		}
		print("ARX_WEBKIT_SITE_SETTINGS_SMOKE clipboard blocked")

		// Back as it was.
		for permission: SitePermission in [.location, .notifications, .clipboard] {
			try await set(permission, nil)
		}
		let unlisted = try WebKitPermissionsSmoke.fixtureAddress(page: self.page, baseURL: baseURL)
		try await engine.command(tab.id, .navigate(unlisted))
		try await wait("The unlisted address did not move the tab back to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		print("ARX_WEBKIT_SITE_SETTINGS_SMOKE_SUCCESS")
		fflush(stdout)
	}

	/// The tab's revealed prompt; on a timeout the page's title says what the page heard instead.
	private static func prompt(
		for tabID: BrowserCore.Tab.ID,
		store: StoreOf<AppFeature>,
		webView: WKWebView,
		_ message: String
	) async throws -> PagePermissionPrompt.State {
		do {
			try await wait(message) {
				store.pagePermissionPrompts.contains { $0.tabID == tabID && $0.isRevealed }
			}
		} catch {
			throw Failure.timedOut("\(message): page title \(webView.title ?? "none")")
		}
		guard let prompt = store.pagePermissionPrompts.first(where: { $0.tabID == tabID }) else {
			throw Failure.timedOut("The prompt went away")
		}
		return prompt
	}

	private static func waitForTitle(
		_ title: String,
		in webView: WKWebView,
		_ message: String
	) async throws {
		do {
			try await wait(message) { webView.title == title }
		} catch {
			throw Failure.timedOut("\(message): page title \(webView.title ?? "none")")
		}
	}

	private static func wait(
		_ message: String,
		_ condition: () -> Bool
	) async throws {
		try await WebKitPermissionsSmoke.wait(message, condition)
	}

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case noWebKitPage
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit site settings fixture isn't a loopback tab with a listable page"
			case .noWebKitPage: "The tab has no WebKit page"
			case let .timedOut(message): message
			}
		}
	}
}

extension WebKitPermissionsSmoke {
	/// The fixture's `page` at the base URL's own, unlisted host.
	fileprivate static func fixtureAddress(
		page: String,
		baseURL: URL
	) throws -> URL {
		try fixtureAddress(page, on: baseURL.host() ?? "127.0.0.1", baseURL: baseURL)
	}
}
#endif
