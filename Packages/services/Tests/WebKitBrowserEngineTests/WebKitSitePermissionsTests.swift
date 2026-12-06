import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// Camera, microphone and pop-ups on WebKit pages (DEV-1362): the site settings decide, Arx's
/// prompt asks, and the answer is written back.
///
/// WebKit holds a windowless page's `getUserMedia` until the page is shown, so it never reaches the
/// delegate here: the decisions are tested on ``WebKitSitePermissions`` and through the router,
/// and the app smoke's `webkit-permissions` phase asks from a page in a window. Pop-ups are tested
/// on a real page.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct WebKitSitePermissionsTests {
	private let profile: Profile.ID = .init(rawValue: UUID())
	private let opener: Profile.ID = .init(rawValue: UUID())
	private let tabID: Tab.ID = .init(rawValue: UUID())
	private let site: String = "https://meet.example"

	private func request(
		_ permissions: [SitePermission],
		tab: Tab.ID? = nil,
		isPrivate: Bool = false,
		origin: String? = nil
	) -> WebKitSitePermissions.Request {
		.init(
			tabID: tab ?? tabID,
			profileID: profile,
			settingsProfileID: isPrivate ? opener : nil,
			isPrivate: isPrivate,
			origin: origin ?? site,
			embedder: nil,
			pageOrigin: origin ?? site,
			permissions: permissions
		)
	}

	@Test
	internal func theSitesRuleThenTheProfilesDefaultThenChromiumsDecide() {
		let listing = SiteSettings(
			defaults: [.init(permission: .camera, setting: .block)],
			exceptions: [
				.init(origin: "https://meet.example", permission: .camera, setting: .allow),
				.init(origin: "[*.]wide.example", permission: .popups, setting: .allow),
			]
		)
		#expect(WebKitSitePermissions.setting(for: .camera, origin: "https://meet.example", in: listing) == .allow)
		#expect(WebKitSitePermissions.setting(for: .camera, origin: "https://other.example", in: listing) == .block)
		#expect(WebKitSitePermissions.setting(for: .microphone, origin: "https://other.example", in: listing) == .ask)
		#expect(WebKitSitePermissions.setting(for: .popups, origin: "https://other.example", in: listing) == .block)
		#expect(WebKitSitePermissions.setting(for: .popups, origin: "https://www.wide.example", in: listing) == .allow)

		// A managed default wins over the person's own site rule; a managed site rule over both.
		let managed = SiteSettings(
			defaults: [.init(permission: .camera, setting: .block, isManaged: true)],
			exceptions: [
				.init(origin: "https://meet.example", permission: .camera, setting: .allow),
				.init(origin: "https://school.example", permission: .camera, setting: .allow, isManaged: true),
			]
		)
		#expect(WebKitSitePermissions.setting(for: .camera, origin: "https://meet.example", in: managed) == .block)
		#expect(WebKitSitePermissions.setting(for: .camera, origin: "https://school.example", in: managed) == .allow)
	}

	@Test
	internal func originsAreTheSiteSettingsForm() {
		#expect(WebKitSitePermissions.origin(of: URL(string: "https://Meet.Example:443/room?x")!) == "https://meet.example")
		#expect(WebKitSitePermissions.origin(of: URL(string: "http://127.0.0.1:8080/")!) == "http://127.0.0.1:8080")
		#expect(WebKitSitePermissions.origin(of: URL(string: "data:text/html,x")!) == nil)
		#expect(WebKitSitePermissions.permissions(.cameraAndMicrophone) == [.camera, .microphone])
	}

	@Test
	internal func allowedAndBlockedSitesAreAnsweredWithoutAPrompt() async {
		let fixture = PermissionsFixture(listing: .init(exceptions: [
			.init(origin: site, permission: .camera, setting: .allow),
			.init(origin: site, permission: .microphone, setting: .block),
		]))

		#expect(await fixture.permissions.decide(request([.camera])))
		#expect(await !fixture.permissions.decide(request([.microphone])))
		#expect(await !fixture.permissions.decide(request([.camera, .microphone])))
		#expect(fixture.prompts.isEmpty)
		#expect(fixture.edits.isEmpty)
	}

	@Test
	internal func aSiteThatAsksShowsThePromptAndAllowIsRemembered() async throws {
		let fixture = PermissionsFixture(listing: .init(exceptions: [
			.init(origin: site, permission: .camera, setting: .allow),
		]))
		let decision = Task { await fixture.permissions.decide(request([.camera, .microphone])) }
		try await fixture.waitFor { !fixture.prompts.isEmpty }

		// Only what isn't allowed yet is asked.
		let token = try #require(fixture.prompts.last?.token)
		let prompt = try #require(fixture.permissions.prompt(tabID, token: token))
		#expect(prompt.permissions == ["microphone"])
		#expect(prompt.requestingOrigin == site)
		#expect(prompt.allowOnce)
		#expect(fixture.permissions.prompt(tabID, token: token + 1) == nil)

		#expect(fixture.permissions.answer(tabID, token: token, decision: .allow) == .answered)
		#expect(await decision.value)
		#expect(fixture.edits == [.setPermission(origin: site, .microphone, .allow)])

		// Answered once, it's gone.
		#expect(fixture.permissions.answer(tabID, token: token, decision: .allow) == .stale)
		#expect(await fixture.permissions.decide(request([.microphone])))
		#expect(fixture.prompts.count == 1)
	}

	@Test(arguments: [
		(BrowserPagePermissionDecision.allowOnce, true, SitePermissionSetting?.none),
		(.block, false, .block),
		(.dismiss, false, nil),
	])
	internal func eachAnswerGrantsAndRemembersWhatItSays(
		decision: BrowserPagePermissionDecision,
		grants: Bool,
		remembered: SitePermissionSetting?
	) async throws {
		let fixture = PermissionsFixture(listing: .init())
		let answer = Task { await fixture.permissions.decide(request([.camera])) }
		try await fixture.waitFor { !fixture.prompts.isEmpty }
		let token = try #require(fixture.prompts.last?.token)

		#expect(fixture.permissions.answer(tabID, token: token, decision: decision) == .answered)

		#expect(await answer.value == grants)
		#expect(fixture.edits == remembered.map { [.setPermission(origin: site, .camera, $0)] } ?? [])
	}

	@Test
	internal func aNewerRequestOrALeavingPageWithdrawsThePrompt() async throws {
		let fixture = PermissionsFixture(listing: .init())
		let first = Task { await fixture.permissions.decide(request([.camera])) }
		try await fixture.waitFor { fixture.prompts.count == 1 }
		let second = Task { await fixture.permissions.decide(request([.microphone])) }
		try await fixture.waitFor { fixture.prompts.count == 2 }

		#expect(await !first.value)
		let token = try #require(fixture.prompts.last?.token)
		#expect(fixture.permissions.prompt(tabID, token: fixture.prompts[0].token) == nil)

		// The same origin keeps it; another one withdraws it, and the app hears 0.
		fixture.permissions.pageShows(URL(string: "https://meet.example/room/2"), in: tabID)
		#expect(fixture.permissions.prompt(tabID, token: token) != nil)
		fixture.permissions.pageShows(URL(string: "https://elsewhere.example/"), in: tabID)

		#expect(await !second.value)
		#expect(fixture.prompts.last?.token == 0)
		#expect(fixture.edits.isEmpty)
	}

	@Test
	internal func aPrivatePageTakesItsOpenersBlocksAndRemembersItsOwnAnswersOnlyForTheWindow() async throws {
		let fixture = PermissionsFixture(listing: .init(exceptions: [
			.init(origin: site, permission: .camera, setting: .allow),
			.init(origin: site, permission: .microphone, setting: .block),
		]))
		#expect(await !fixture.permissions.decide(request([.microphone], isPrivate: true)))
		#expect(fixture.prompts.isEmpty)
		#expect(fixture.reads == [opener])

		// The opener's grant isn't the window's: it asks.
		let answer = Task { await fixture.permissions.decide(request([.camera], isPrivate: true)) }
		try await fixture.waitFor { !fixture.prompts.isEmpty }
		_ = fixture.permissions.answer(tabID, token: fixture.prompts[0].token, decision: .allow)
		#expect(await answer.value)
		#expect(fixture.edits.isEmpty)

		#expect(await fixture.permissions.decide(request([.camera], isPrivate: true)))
		#expect(fixture.prompts.count == 1)

		fixture.permissions.endPrivateSession(profile)
		let again = Task { await fixture.permissions.decide(request([.camera], isPrivate: true)) }
		try await fixture.waitFor { fixture.prompts.count == 2 }
		fixture.permissions.withdraw(tabID)
		#expect(await !again.value)
	}

	@Test
	internal func aPrivateWindowsOwnGrantGivesWayToItsOpenersLaterBlock() async throws {
		let fixture = PermissionsFixture(listing: .init())
		let answer = Task { await fixture.permissions.decide(request([.camera], isPrivate: true)) }
		try await fixture.waitFor { !fixture.prompts.isEmpty }
		_ = fixture.permissions.answer(tabID, token: fixture.prompts[0].token, decision: .allow)
		#expect(await answer.value)

		fixture.listing = .init(exceptions: [.init(origin: site, permission: .camera, setting: .block)])
		fixture.permissions.settingsChanged(for: opener)

		#expect(await !fixture.permissions.decide(request([.camera], isPrivate: true)))
		#expect(fixture.prompts.count == 1)
	}

	@Test
	internal func aBlockTakesBackWhatAFrameWasGranted() async throws {
		let frame = "https://widget.example"
		let fixture = PermissionsFixture(listing: .init(exceptions: [
			.init(origin: frame, permission: .microphone, setting: .allow),
		]))
		var framed = request([.microphone], origin: frame)
		framed.pageOrigin = site
		#expect(await fixture.permissions.decide(framed))
		#expect(!fixture.permissions.revokes(.microphone, in: tabID, profile: profile, settingsProfile: nil, isPrivate: false))

		fixture.listing = .init(exceptions: [.init(origin: frame, permission: .microphone, setting: .block)])
		fixture.permissions.settingsChanged(for: profile)
		_ = await fixture.permissions.siteSettings(for: profile)

		#expect(fixture.permissions.revokes(.microphone, in: tabID, profile: profile, settingsProfile: nil, isPrivate: false))
		#expect(!fixture.permissions.revokes(.camera, in: tabID, profile: profile, settingsProfile: nil, isPrivate: false))
		#expect(!fixture.permissions.revokes(.microphone, in: .init(rawValue: UUID()), profile: profile, settingsProfile: nil, isPrivate: false))

		// A page on another origin keeps nothing it was granted.
		fixture.permissions.pageShows(URL(string: "https://elsewhere.example/"), in: tabID)
		#expect(!fixture.permissions.revokes(.microphone, in: tabID, profile: profile, settingsProfile: nil, isPrivate: false))
	}

	@Test
	internal func aRequestWhosePageWentWhileTheSettingsWereReadIsDropped() async throws {
		let fixture = PermissionsFixture(listing: .init())
		fixture.readDelay = .milliseconds(200)
		fixture.permissions.pageShows(URL(string: "https://meet.example/"), in: tabID)
		let answer = Task { await fixture.permissions.decide(request([.camera])) }
		try await fixture.waitFor { !fixture.reads.isEmpty }

		fixture.permissions.withdraw(tabID)

		#expect(await !answer.value)
		#expect(fixture.prompts.allSatisfy { $0.token == 0 })
		#expect(fixture.permissions.prompt(tabID, token: 1) == nil)
	}

	@Test
	internal func aChangeDuringAReadIsReadAgain() async throws {
		let fixture = PermissionsFixture(listing: .init())
		fixture.readDelay = .milliseconds(200)
		let first = Task { await fixture.permissions.siteSettings(for: profile) }
		try await fixture.waitFor { fixture.reads.count == 1 }

		fixture.listing = .init(exceptions: [.init(origin: site, permission: .popups, setting: .allow)])
		fixture.permissions.settingsChanged(for: profile)

		#expect(await first.value == fixture.listing)
		#expect(fixture.reads.count == 2)
		#expect(fixture.permissions.allowsPopups(at: URL(string: site), profile: profile, settingsProfile: nil))
	}

	@Test
	internal func aBlockThatArrivesWhileThePromptWaitsWins() async throws {
		let fixture = PermissionsFixture(listing: .init())
		let answer = Task { await fixture.permissions.decide(request([.camera])) }
		try await fixture.waitFor { !fixture.prompts.isEmpty }

		fixture.listing = .init(exceptions: [.init(origin: site, permission: .camera, setting: .block)])
		fixture.permissions.settingsChanged(for: profile)
		_ = fixture.permissions.answer(tabID, token: fixture.prompts[0].token, decision: .allowOnce)

		#expect(await !answer.value)
		#expect(!fixture.permissions.revokes(.camera, in: tabID, profile: profile, settingsProfile: nil, isPrivate: false))
	}

	@Test
	internal func popUpsFollowTheSettingOnceItsRead() async throws {
		let fixture = PermissionsFixture(listing: .init(exceptions: [
			.init(origin: site, permission: .popups, setting: .allow),
		]))
		var changed: [Profile.ID] = []
		fixture.permissions.onChange = { changed.append($0) }
		let url = URL(string: "https://meet.example/room")!

		// Not read yet: only a click opens one, and the read reports when it's done.
		#expect(!fixture.permissions.allowsPopups(at: url, profile: profile, settingsProfile: nil))
		try await fixture.waitFor { changed == [profile] }
		#expect(fixture.permissions.allowsPopups(at: url, profile: profile, settingsProfile: nil))
		#expect(!fixture.permissions.allowsPopups(at: URL(string: "https://other.example/")!, profile: profile, settingsProfile: nil))

		// A change elsewhere is read again.
		fixture.listing = .init()
		fixture.permissions.settingsChanged(for: profile)
		try await fixture.waitFor { changed.count == 2 }
		#expect(!fixture.permissions.allowsPopups(at: url, profile: profile, settingsProfile: nil))
	}

	/// A change that arrives as a read reports its settings, before that read has finished, is
	/// read again: the read's end used to count as still reading, so nothing read the change.
	@Test
	internal func aChangeAsAReadReportsIsReadAgain() async throws {
		let fixture = PermissionsFixture(listing: .init(exceptions: [
			.init(origin: site, permission: .popups, setting: .allow),
		]))
		var changed: [Profile.ID] = []
		fixture.permissions.onChange = { [weak fixture] profile in
			changed.append(profile)
			guard changed.count == 1, let fixture else { return }
			fixture.listing = .init()
			fixture.permissions.settingsChanged(for: profile)
		}
		let url = URL(string: "https://meet.example/room")!

		#expect(!fixture.permissions.allowsPopups(at: url, profile: profile, settingsProfile: nil))
		try await fixture.waitFor { changed.count == 2 }
		#expect(fixture.reads == [profile, profile])
		#expect(!fixture.permissions.allowsPopups(at: url, profile: profile, settingsProfile: nil))
	}

	// MARK: - The router

	@Test
	internal func theRouterHandsAWebKitPagesPromptToTheAppAndTakesItsAnswer() async throws {
		let chromium = SiteSettingsChromium(listing: .init())
		let router = PageEngineRouter(
			chromium: chromium.client,
			chromiumSurface: .init(attach: { _, _ in }, detach: { _ in }),
			pages: .init(stores: .inMemory)
		)
		router.siteCookies = { _, _, _ in [] }
		var prompts: [(Tab.ID, UInt64)] = []
		router.onPagePermissionPrompt = { prompts.append(($0, $1)) }
		let netflix = "https://www.netflix.com"
		let tab = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com")!)
		)
		try await router.client.open(tab)
		#expect(router.engine(tab.id) == .webKit)
		let page = try #require(router.pages.page(tab.id))
		#expect(page.mediaCapture != nil)
		#expect(page.allowsPopups != nil)

		let decision = Task { await router.sitePermissions.decide(request([.camera], tab: tab.id, origin: netflix)) }
		for _ in 0 ..< 200 where prompts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
		let token = try #require(prompts.last?.1)
		#expect(prompts.last?.0 == tab.id)
		#expect(router.client.pagePermissionPrompt(tab.id, token)?.permissions == ["camera"])

		#expect(router.client.answerPagePermissionPrompt(tab.id, token, .allow, nil) == .answered)
		#expect(await decision.value)
		#expect(chromium.edits == [.setPermission(origin: netflix, .camera, .allow)])
		#expect(router.client.answerPagePermissionPrompt(tab.id, token, .allow, nil) == .stale)

		// Closing the tab withdraws a prompt still waiting.
		let closing = Task { await router.sitePermissions.decide(request([.microphone], tab: tab.id, origin: netflix)) }
		for _ in 0 ..< 200 where prompts.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
		router.client.close(tab.id)
		#expect(await !closing.value)
		#expect(prompts.last?.1 == 0)
	}

	// MARK: - A real page

	/// WebKit asks only a delegate that answers its Objective-C selector; a Swift method under
	/// another name is never called, and WebKit shows its own prompt.
	@Test
	internal func thePageAnswersWebKitsMediaCaptureRequest() {
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: profile,
			isPrivate: true,
			dataStore: .nonPersistent(),
			swipes: false
		)
		defer { page.close() }

		#expect(page.responds(to: NSSelectorFromString(
			"webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:"
		)))
	}

	/// A script that opens a window as the document is parsed runs before the page hears that
	/// the document committed. WebKit lets a Mac's pages open windows by default, so the site's
	/// setting has to be in place by then: on CI's busy runner on 6 Dec, a blocked site's page
	/// opened one 50 ms in.
	@Test(arguments: [false, true])
	internal func aScriptOpeningAWindowAsThePageLoadsFollowsItsSitesSetting(allows: Bool) async throws {
		let server = try LoopbackPageServer(pages: [
			"/opener": "<!doctype html><script>window.open('/popup')</script>",
		])
		let base = try await server.start()
		defer { server.stop() }

		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: profile,
			isPrivate: true,
			dataStore: .nonPersistent(),
			swipes: false
		)
		defer { page.close() }
		page.allowsPopups = { _ in allows }
		var opened: [URL] = []
		page.onNewTab = { url, _ in opened.append(url) }
		var committed = false
		page.load(base.appending(path: "opener"))
		for _ in 0 ..< 250 where opened.isEmpty && !(committed && !allows) {
			try await Task.sleep(for: .milliseconds(20))
			committed = page.webView.url?.path() == "/opener" && !page.webView.isLoading
		}
		if !allows { try await Task.sleep(for: .milliseconds(300)) }

		#expect(opened.map { $0.path() } == (allows ? ["/popup"] : []))
	}

	@Test
	internal func aPageOpensAWindowWithoutAClickOnlyWhenItsSiteAllowsPopUps() async throws {
		let server = try LoopbackPageServer(pages: [
			"/opener": "<!doctype html><script>setTimeout(() => window.open('/popup'), 50)</script>",
		])
		let base = try await server.start()
		defer { server.stop() }

		for allows in [false, true] {
			let page = WebKitPage(
				tabID: .init(rawValue: UUID()),
				profileID: profile,
				isPrivate: true,
				dataStore: .nonPersistent(),
				swipes: false
			)
			var asked: [URL?] = []
			page.allowsPopups = { url in
				asked.append(url)
				return allows
			}
			var opened: [URL] = []
			page.onNewTab = { url, _ in opened.append(url) }

			page.load(base.appending(path: "opener"))
			for _ in 0 ..< 100 where opened.isEmpty { try await Task.sleep(for: .milliseconds(20)) }

			#expect(asked.first??.path() == "/opener")
			#expect(opened.map { $0.path() } == (allows ? ["/popup"] : []))
			#expect(page.webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically == allows)
			page.close()
		}
	}
}

@MainActor
private final class PermissionsFixture {
	internal var listing: SiteSettings
	internal var reads: [Profile.ID] = []

	/// How long a read takes; it answers the listing as it was when it started.
	internal var readDelay: Duration?
	internal var edits: [SiteSettingsEdit] = []
	internal var prompts: [(tab: Tab.ID, token: UInt64)] = []
	internal var permissions: WebKitSitePermissions!

	internal init(listing: SiteSettings) {
		self.listing = listing
		permissions = .init(
			read: { [weak self] profile in
				guard let self else { return nil }
				self.reads.append(profile)
				let listing = self.listing
				if let delay = self.readDelay { try? await Task.sleep(for: delay) }
				return listing
			},
			write: { [weak self] _, edit in
				guard let self else { return nil }
				self.edits.append(edit)
				if case let .setPermission(origin?, permission, setting) = edit {
					var exceptions = self.listing.exceptions.filter { $0.origin != origin || $0.permission != permission }
					if let setting { exceptions.append(.init(origin: origin, permission: permission, setting: setting)) }
					self.listing = .init(defaults: self.listing.defaults, exceptions: exceptions)
				}
				return self.listing
			}
		)
		permissions.onPrompt = { [weak self] tab, token in self?.prompts.append((tab, token)) }
	}

	internal func waitFor(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 200 where !condition() {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(condition())
	}
}

/// A Chromium client with site settings and nothing else; WebKit pages need no Chromium page.
@MainActor
private final class SiteSettingsChromium {
	internal var listing: SiteSettings
	internal var edits: [SiteSettingsEdit] = []

	internal init(listing: SiteSettings) {
		self.listing = listing
	}

	internal var client: BrowserEngineClient {
		var client = BrowserEngineClient(status: { .ready })
		client.siteSettings = { [weak self] _ throws(SiteSettingsFailure) in
			guard let self else { throw .unavailable }
			return self.listing
		}
		client.changeSiteSettings = { [weak self] _, edit throws(SiteSettingsFailure) in
			guard let self else { throw .unavailable }
			self.edits.append(edit)
			return self.listing
		}
		return client
	}
}
