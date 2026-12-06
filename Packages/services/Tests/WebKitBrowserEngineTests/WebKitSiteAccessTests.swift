import AppKit
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// Location, notifications and clipboard reads on WebKit pages follow the profile's site settings
/// through the page's site-access shim: Allow answers at once, Block refuses without asking, and
/// Ask shows Arx's prompt and remembers the answer. Real windowless pages on a loopback origin.
@Suite(.serialized, .timeLimit(.minutes(2)))
@MainActor
internal struct WebKitSiteAccessTests {
	private static let fixedPosition = WebKitPosition(latitude: 50.45, longitude: 30.52, accuracy: 25)

	// MARK: - Location

	@Test(arguments: [SitePermissionSetting.allow, .block])
	internal func locationFollowsAnAllowOrABlockWithoutAsking(setting: SitePermissionSetting) async throws {
		let fixture = try await SiteAccessFixture(setting: setting, for: .location)
		defer { fixture.stop() }

		let result = try await fixture.run(Self.getPosition)
		if setting == .allow {
			#expect(result["latitude"] as? Double == 50.45, "\(result)")
			#expect(result["longitude"] as? Double == 30.52)
			#expect(result["accuracy"] as? Double == 25)
			#expect(result["isPosition"] as? Bool == true)
		} else {
			#expect(result["code"] as? Int == 1)
			#expect(result["isError"] as? Bool == true)
		}
		#expect(fixture.prompts.isEmpty)
		#expect(try await fixture.run(Self.query("geolocation"))["state"] as? String == (setting == .allow ? "granted" : "denied"))
	}

	@Test
	internal func locationAsksAndRemembersTheAnswer() async throws {
		let fixture = try await SiteAccessFixture(setting: .ask, for: .location, answer: .allow)
		defer { fixture.stop() }

		#expect(try await fixture.run(Self.query("geolocation"))["state"] as? String == "prompt")
		let result = try await fixture.run(Self.getPosition)
		#expect(result["latitude"] as? Double == 50.45)

		// The app reads the engine's name for location, and Allow this time is offered.
		let prompt = try #require(fixture.shownPrompts.first)
		#expect(prompt.permissions == ["geolocation"])
		#expect(prompt.allowOnce)
		#expect(prompt.requestingOrigin == fixture.origin)
		#expect(fixture.edits == [.setPermission(origin: fixture.origin, .location, .allow)])

		// Asked once.
		_ = try await fixture.run(Self.getPosition)
		#expect(fixture.shownPrompts.count == 1)
	}

	@Test
	internal func locationAskedAndBlockedIsDeniedAndRemembered() async throws {
		let fixture = try await SiteAccessFixture(setting: .ask, for: .location, answer: .block)
		defer { fixture.stop() }

		#expect(try await fixture.run(Self.getPosition)["code"] as? Int == 1)
		#expect(fixture.edits == [.setPermission(origin: fixture.origin, .location, .block)])
	}

	@Test
	internal func allowThisTimeHoldsForTheDocumentWithoutWriting() async throws {
		let fixture = try await SiteAccessFixture(setting: .ask, for: .location, answer: .allowOnce)
		defer { fixture.stop() }

		#expect(try await fixture.run(Self.getPosition)["latitude"] as? Double == 50.45)
		#expect(try await fixture.run(Self.getPosition)["latitude"] as? Double == 50.45)
		#expect(fixture.shownPrompts.count == 1)
		#expect(fixture.edits.isEmpty)
	}

	@Test
	internal func aWatchReportsUntilItsCleared() async throws {
		let fixture = try await SiteAccessFixture(setting: .allow, for: .location)
		defer { fixture.stop() }

		let result = try await fixture.run("""
		return await new Promise((resolve) => {
			const id = navigator.geolocation.watchPosition((position) => {
				navigator.geolocation.clearWatch(id);
				resolve({ latitude: position.coords.latitude, id });
			}, (error) => resolve({ code: error.code }));
		});
		""")
		#expect(result["latitude"] as? Double == 50.45)
	}

	@Test
	internal func macOSRefusingLocationServicesIsADenial() async throws {
		let fixture = try await SiteAccessFixture(
			setting: .allow,
			for: .location,
			location: .fixed(Self.fixedPosition, failure: .denied)
		)
		defer { fixture.stop() }

		#expect(try await fixture.run(Self.getPosition)["code"] as? Int == 1)
	}

	@Test
	internal func aFrameOfAnotherSiteGetsNothing() async throws {
		let other = try LoopbackPageServer(pages: [
			"/frame": """
			<!doctype html><script>
			navigator.geolocation.getCurrentPosition(
				() => parent.postMessage({ code: 0 }, '*'),
				(error) => parent.postMessage({ code: error.code }, '*'));
			</script>
			""",
		])
		let otherBase = try await other.start()
		defer { other.stop() }
		let otherOrigin = try #require(WebKitSitePermissions.origin(of: otherBase))

		let fixture = try await SiteAccessFixture(
			setting: .allow,
			for: .location,
			page: """
			<!doctype html><script>
			window.frameAnswer = new Promise((resolve) => addEventListener('message', (event) => resolve(event.data.code)));
			</script><iframe src='\(otherBase.appending(path: "frame").absoluteString)'></iframe>
			"""
		)
		defer { fixture.stop() }

		let result = try await fixture.run("return { code: await window.frameAnswer };")
		#expect(result["code"] as? Int == 1)
		#expect(fixture.prompts.isEmpty)
		#expect(!fixture.sitePermissionOrigins.contains(otherOrigin))
	}

	// MARK: - Notifications

	@Test
	internal func anAllowedSiteShowsANotificationAndItsClickFires() async throws {
		let fixture = try await SiteAccessFixture(setting: .allow, for: .notifications)
		defer { fixture.stop() }

		let shown = try await fixture.run("""
		await Notification.requestPermission();
		const permission = Notification.permission;
		window.clicks = 0;
		const notification = new Notification('Episode ready', { body: 'Watch now', tag: 'new' });
		notification.onclick = () => { window.clicks += 1; };
		window.fixtureNotification = notification;
		const event = await new Promise((resolve) => {
			notification.addEventListener('show', () => resolve('show'));
			notification.addEventListener('error', () => resolve('error'));
		});
		return { permission, event, isTarget: notification instanceof EventTarget };
		""")
		#expect(shown["permission"] as? String == "granted")
		#expect(shown["event"] as? String == "show")
		#expect(fixture.prompts.isEmpty)
		let notification = try #require(fixture.notifications.first)
		#expect(notification.title == "Episode ready")
		#expect(notification.body == "Watch now")
		#expect(notification.tag == "new")
		#expect(notification.origin == fixture.origin)

		fixture.page.notificationClicked(notification.id)
		var clicks = 0
		for _ in 0 ..< 100 where clicks == 0 {
			clicks = try await fixture.run("return { clicks: window.clicks };")["clicks"] as? Int ?? 0
			if clicks == 0 { try await Task.sleep(for: .milliseconds(20)) }
		}
		#expect(clicks == 1)

		_ = try await fixture.run("window.fixtureNotification.close(); return {};")
		for _ in 0 ..< 100 where fixture.closed.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
		#expect(fixture.closed == [notification.id])
	}

	@Test
	internal func aBlockedSiteIsDeniedWithoutAsking() async throws {
		let fixture = try await SiteAccessFixture(setting: .block, for: .notifications)
		defer { fixture.stop() }

		let result = try await fixture.run("""
		const answer = await Notification.requestPermission();
		const notification = new Notification('Nope');
		const event = await new Promise((resolve) => {
			notification.onshow = () => resolve('show');
			notification.onerror = () => resolve('error');
		});
		return { answer, permission: Notification.permission, event };
		""")
		#expect(result["answer"] as? String == "denied")
		#expect(result["permission"] as? String == "denied")
		#expect(result["event"] as? String == "error")
		#expect(fixture.notifications.isEmpty)
		#expect(fixture.prompts.isEmpty)
	}

	@Test(arguments: [
		(BrowserPagePermissionDecision.allow, "granted", SitePermissionSetting?.some(.allow)),
		(.block, "denied", .block),
		(.dismiss, "default", nil),
	])
	internal func anAskingSitesRequestShowsThePrompt(
		answer: BrowserPagePermissionDecision,
		expected: String,
		remembered: SitePermissionSetting?
	) async throws {
		let fixture = try await SiteAccessFixture(setting: .ask, for: .notifications, answer: answer)
		defer { fixture.stop() }

		#expect(try await fixture.run("return { permission: Notification.permission };")["permission"] as? String == "default")
		let result = try await fixture.run("return { answer: await Notification.requestPermission() };")
		#expect(result["answer"] as? String == expected)

		// No Allow this time for notifications, as in Chromium.
		let prompt = try #require(fixture.shownPrompts.first)
		#expect(prompt.permissions == ["notifications"])
		#expect(!prompt.allowOnce)
		#expect(fixture.edits == remembered.map { [.setPermission(origin: fixture.origin, .notifications, $0)] } ?? [])
	}

	@Test
	internal func aChangedSettingReachesNotificationPermission() async throws {
		let fixture = try await SiteAccessFixture(setting: .ask, for: .notifications)
		defer { fixture.stop() }

		#expect(try await fixture.run("return { permission: Notification.permission };")["permission"] as? String == "default")
		fixture.listing = .init(exceptions: [.init(origin: fixture.origin, permission: .notifications, setting: .allow)])
		fixture.permissions.settingsChanged(for: fixture.profile)
		_ = await fixture.permissions.siteSettings(for: fixture.profile)
		fixture.page.siteAccessChanged()

		var permission = ""
		for _ in 0 ..< 100 where permission != "granted" {
			permission = try await fixture.run("return { permission: Notification.permission };")["permission"] as? String ?? ""
			if permission != "granted" { try await Task.sleep(for: .milliseconds(20)) }
		}
		#expect(permission == "granted")
	}

	// MARK: - Clipboard

	@Test(arguments: [SitePermissionSetting.allow, .block])
	internal func clipboardReadsFollowAnAllowOrABlockWithoutAsking(setting: SitePermissionSetting) async throws {
		let fixture = try await SiteAccessFixture(setting: setting, for: .clipboard)
		defer { fixture.stop() }

		fixture.page.pasteboard.clearContents()
		fixture.page.pasteboard.setString("copied text", forType: .string)
		let result = try await fixture.run(Self.readText)
		if setting == .allow {
			#expect(result["text"] as? String == "copied text")
			let items = try await fixture.run("""
			const items = await navigator.clipboard.read();
			const blob = await items[0].getType('text/plain');
			return { count: items.length, types: items[0].types, text: await blob.text() };
			""")
			#expect(items["count"] as? Int == 1)
			#expect(items["types"] as? [String] == ["text/plain"])
			#expect(items["text"] as? String == "copied text")
		} else {
			#expect(result["error"] as? String == "NotAllowedError")
		}
		#expect(fixture.prompts.isEmpty)
		#expect(try await fixture.run(Self.query("clipboard-read"))["state"] as? String == (setting == .allow ? "granted" : "denied"))
	}

	@Test(arguments: [
		(BrowserPagePermissionDecision.allow, true),
		(.block, false),
	])
	internal func anAskingSitesClipboardReadShowsThePrompt(
		answer: BrowserPagePermissionDecision,
		reads: Bool
	) async throws {
		let fixture = try await SiteAccessFixture(setting: .ask, for: .clipboard, answer: answer)
		defer { fixture.stop() }

		fixture.page.pasteboard.clearContents()
		fixture.page.pasteboard.setString("copied text", forType: .string)
		let result = try await fixture.run(Self.readText)
		#expect(result["text"] as? String == (reads ? "copied text" : nil))
		let prompt = try #require(fixture.shownPrompts.first)
		#expect(prompt.permissions == ["clipboard"])
		#expect(!prompt.allowOnce)
		#expect(fixture.edits == [.setPermission(origin: fixture.origin, .clipboard, reads ? .allow : .block)])
	}

	// MARK: - The router

	@Test
	internal func theRouterPostsANotificationAndRoutesItsClicks() async throws {
		let router = PageEngineRouter(
			chromium: Self.chromium(.init(exceptions: [
				.init(origin: "https://www.netflix.com", permission: .notifications, setting: .allow),
			])),
			chromiumSurface: .init(attach: { _, _ in }, detach: { _ in }),
			pages: .init(stores: .inMemory)
		)
		router.siteCookies = { _, _, _ in [] }
		var posted: [WebKitNotifications.Content] = []
		var removed: [[String]] = []
		router.siteAccess.notifications.post = { posted.append($0); return true }
		router.siteAccess.notifications.remove = { removed.append($0) }
		var activations: [Tab.ID] = []
		var clicks: [BrowserNotificationClick] = []
		router.siteAccess.onNotificationActivation = { activations.append($0) }
		router.siteAccess.onNotificationClick = { clicks.append($0) }

		let profile = Profile.ID(rawValue: UUID())
		let tab = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com")!)
		)
		try await router.client.open(tab)
		let page = try #require(router.pages.page(tab.id))
		let notify = try #require(page.notify)
		#expect(await page.sitePermission?(.notifications, "https://www.netflix.com", false) == .granted)

		let shown = await notify(.init(id: "n1", title: "New episode", body: "", tag: "", isSilent: false, origin: "https://www.netflix.com"))
		#expect(shown)
		let content = try #require(posted.first)
		#expect(content.identifier.hasPrefix(WebKitNotifications.identifierPrefix))
		#expect(content.subtitle == "www.netflix.com")
		#expect(content.origin == "https://www.netflix.com")

		// Open: the tab comes forward.
		router.siteAccess.notifications.clicked(content.identifier)
		#expect(activations == [tab.id])
		#expect(clicks.isEmpty)

		// A tag replaces the site's earlier notification with the same one.
		_ = await notify(.init(id: "n2", title: "A", body: "", tag: "t", isSilent: true, origin: "https://www.netflix.com"))
		_ = await notify(.init(id: "n3", title: "B", body: "", tag: "t", isSilent: true, origin: "https://www.netflix.com"))
		#expect(posted[1].identifier == posted[2].identifier)
		page.closeNotification?("n3")
		#expect(removed == [[posted[2].identifier]])

		// Closed: Arx opens the site in the profile.
		router.client.close(tab.id)
		router.siteAccess.notifications.clicked(content.identifier)
		#expect(activations == [tab.id])
		#expect(clicks == [.init(
			profileID: profile,
			origin: URL(string: "https://www.netflix.com")!,
			isPersistent: false,
			isHandled: false,
			pageIsGone: true
		)])
	}

	@Test
	internal func aPrivatePageGetsNoNotificationsAndFollowsItsOpenersBlocks() async throws {
		let opener = Profile.ID(rawValue: UUID())
		let router = PageEngineRouter(
			chromium: Self.chromium(.init(exceptions: [
				.init(origin: "https://www.netflix.com", permission: .notifications, setting: .allow),
				.init(origin: "https://www.netflix.com", permission: .location, setting: .block),
				.init(origin: "https://www.netflix.com", permission: .clipboard, setting: .allow),
			])),
			chromiumSurface: .init(attach: { _, _ in }, detach: { _ in }),
			pages: .init(stores: .inMemory)
		)
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			swipes: false
		)
		defer { page.close() }
		let tab = Tab(
			id: page.tabID,
			profileID: page.profileID,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com")!)
		)
		router.connectSiteAccess(page, tab: tab, isPrivate: true, settingsProfile: opener)

		#expect(await page.sitePermission?(.notifications, "https://www.netflix.com", true) == .denied)
		#expect(await page.sitePermission?(.location, "https://www.netflix.com", true) == .denied)

		// The opener's grant isn't the window's.
		#expect(await page.sitePermission?(.clipboard, "https://www.netflix.com", false) == .prompt)
	}

	// MARK: - Scripts

	private static let getPosition = """
	return await new Promise((resolve) => navigator.geolocation.getCurrentPosition(
		(position) => resolve({
			latitude: position.coords.latitude,
			longitude: position.coords.longitude,
			accuracy: position.coords.accuracy,
			isPosition: position instanceof GeolocationPosition
		}),
		(error) => resolve({ code: error.code, isError: error instanceof GeolocationPositionError })
	));
	"""

	private static let readText = """
	try {
		return { text: await navigator.clipboard.readText() };
	} catch (error) {
		return { error: error.name };
	}
	"""

	private static func query(_ name: String) -> String {
		"""
		const status = await navigator.permissions.query({ name: '\(name)' });
		return { state: status.state, name: status.name };
		"""
	}

	/// A Chromium client with site settings and nothing else.
	private static func chromium(_ listing: SiteSettings) -> BrowserEngineClient {
		var client = BrowserEngineClient(status: { .ready })
		client.siteSettings = { _ throws(SiteSettingsFailure) in listing }
		client.changeSiteSettings = { _, _ throws(SiteSettingsFailure) in listing }
		return client
	}
}

/// A windowless page on a loopback origin whose site-access shim asks a real
/// ``WebKitSitePermissions`` over one site's settings, and a prompt that answers itself.
@MainActor
private final class SiteAccessFixture {
	internal let profile: Profile.ID = .init(rawValue: UUID())
	internal let page: WebKitPage
	internal let permissions: WebKitSitePermissions
	internal let origin: String
	internal var listing: SiteSettings
	internal var edits: [SiteSettingsEdit] = []
	internal var prompts: [UInt64] = []
	internal var shownPrompts: [BrowserPagePermissionPrompt] = []
	internal var notifications: [WebKitPageNotification] = []
	internal var closed: [String] = []
	internal var sitePermissionOrigins: [String] = []
	private let server: LoopbackPageServer

	internal init(
		setting: SitePermissionSetting,
		for permission: SitePermission,
		answer: BrowserPagePermissionDecision? = nil,
		location: WebKitLocation = .fixed(.init(latitude: 50.45, longitude: 30.52, accuracy: 25)),
		page html: String = "<!doctype html><title>Site</title>"
	) async throws {
		server = try LoopbackPageServer(pages: ["/site": html])
		let base = try await server.start()
		origin = try #require(WebKitSitePermissions.origin(of: base))
		listing = .init(exceptions: setting == .ask ? [] : [.init(origin: origin, permission: permission, setting: setting)])
		page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: profile,
			isPrivate: false,
			dataStore: .nonPersistent(),
			swipes: false
		)
		page.pasteboard = NSPasteboard(name: .init("arx-site-access-\(UUID().uuidString)"))
		permissions = WebKitSitePermissions(read: { _ in nil }, write: { _, _ in nil })
		permissions.read = { [weak self] _ in self?.listing }
		permissions.write = { [weak self] _, edit in
			guard let self else { return nil }
			self.edits.append(edit)
			if case let .setPermission(origin?, permission, setting) = edit {
				var exceptions = self.listing.exceptions.filter { $0.origin != origin || $0.permission != permission }
				if let setting { exceptions.append(.init(origin: origin, permission: permission, setting: setting)) }
				self.listing = .init(defaults: self.listing.defaults, exceptions: exceptions)
			}
			return self.listing
		}
		let tabID = page.tabID
		permissions.onPrompt = { [weak self] tab, token in
			guard let self, token != 0 else { return }
			self.prompts.append(token)
			if let prompt = self.permissions.prompt(tab, token: token) { self.shownPrompts.append(prompt) }
			guard let answer else { return }
			Task { @MainActor in _ = self.permissions.answer(tab, token: token, decision: answer) }
		}
		let profile = profile
		page.sitePermission = { [weak self] permission, origin, asks in
			guard let self else { return .denied }
			self.sitePermissionOrigins.append(origin)
			let request = WebKitSitePermissions.Request(
				tabID: tabID,
				profileID: profile,
				settingsProfileID: nil,
				isPrivate: false,
				origin: origin,
				embedder: nil,
				pageOrigin: origin,
				permissions: [permission]
			)
			return asks ? await self.permissions.access(request) : await self.permissions.state(request)
		}
		page.locate = { precise, age throws(WebKitLocationFailure) in try await location.locate(precise, age) }
		page.notify = { [weak self] notification in
			self?.notifications.append(notification)
			return true
		}
		page.closeNotification = { [weak self] id in self?.closed.append(id) }

		page.load(base.appending(path: "site"))
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		sitePermissionOrigins = []
	}

	/// Runs `script` in the page's own world, where the shim is, and returns its JSON object.
	/// Runs a script on the page. A loaded runner has taken over 5 s to bring a position from the
	/// app to the page (5 Dec), so scripts here set no timeouts of their own and get 30 s.
	internal func run(_ script: String) async throws -> [String: Any] {
		let outcome = try await page.evaluate(script, in: .page, maximumBytes: 100_000, timeout: .seconds(30))
		guard case let .value(text) = outcome else {
			Issue.record("The script didn't return a value: \(outcome)")
			return [:]
		}
		return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
	}

	internal func stop() {
		page.close()
		page.pasteboard.releaseGlobally()
		server.stop()
	}
}
