import BrowserCore
import BrowserEngineClient
import Foundation
import Testing

@testable import WebKitBrowserEngine

/// The engine switch (ARX_ENGINE_HOT_SWAP): a tab moves alone to the other engine and stays
/// there, whatever Settings › Advanced › WebKit's list says.
@Suite(.serialized)
@MainActor
internal struct PageEngineRouterSwapTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private func tab(_ address: String) -> Tab {
		.init(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: address)!)
		)
	}

	private func fixture() -> RouterFixture {
		let fixture = RouterFixture()
		fixture.router.swapsTabEngines = true
		return fixture
	}

	@Test
	internal func withoutTheSwitchNothingSwaps() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		#expect(await !fixture.router.swap(news.id, to: .webKit))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.router.pinnedEngine(news.id) == nil)
	}

	@Test
	internal func aSwappedTabStaysInWebKitAtUnlistedSecureAddresses() async throws {
		let fixture = fixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		#expect(await fixture.router.pageEngines.swap(news.id, .webKit))
		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(fixture.router.pinnedEngine(news.id) == .webKit)
		// The page's scroll position was read before it left Chromium.
		#expect(fixture.chromium.readerScripts == [news.id])
		// The site isn't listed: only this tab moved.
		#expect(!fixture.preferences.sites.contains("news.example"))

		// Unlisted, but the tab is held in WebKit.
		try await fixture.client.command(news.id, .navigate(URL(string: "https://other.example/")!))
		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(fixture.chromium.opened == [news.id])

		// WebKit takes only secure pages: an http one shows in Chromium.
		try await fixture.client.command(news.id, .navigate(URL(string: "http://plain.example/")!))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.router.pinnedEngine(news.id) == .webKit)
	}

	@Test
	internal func aChromiumPinKeepsAListedSiteInChromium() async throws {
		let fixture = fixture()
		let netflix = tab("https://www.netflix.com/browse")
		try await fixture.client.open(netflix)
		#expect(fixture.router.engine(netflix.id) == .webKit)

		#expect(await fixture.router.swap(netflix.id, to: .chromium))
		#expect(fixture.router.engine(netflix.id) == .chromium)
		#expect(fixture.router.pages.page(netflix.id) == nil)

		// A typed listed address no longer moves the tab to WebKit.
		try await fixture.client.command(netflix.id, .navigate(URL(string: "https://www.netflix.com/title/1")!))
		#expect(fixture.router.engine(netflix.id) == .chromium)
		#expect(fixture.router.pages.page(netflix.id) == nil)
	}

	@Test
	internal func theSitesOtherTabsFollowTheList() async throws {
		let fixture = fixture()
		let first = tab("https://www.netflix.com/browse")
		let second = tab("https://www.netflix.com/browse")
		try await fixture.client.open(first)
		try await fixture.client.open(second)

		#expect(await fixture.router.swap(first.id, to: .chromium))

		#expect(fixture.router.engine(first.id) == .chromium)
		#expect(fixture.router.engine(second.id) == .webKit)
		#expect(fixture.router.pinnedEngine(second.id) == nil)
		#expect(fixture.preferences.sites.contains("netflix.com"))
	}

	@Test
	internal func aRefusedUnloadLeavesThePinAsItWas() async throws {
		let fixture = fixture()
		fixture.chromium.permitsClosing = false
		let form = tab("https://form.example/")
		try await fixture.client.open(form)

		#expect(await !fixture.router.swap(form.id, to: .webKit))
		#expect(fixture.router.engine(form.id) == .chromium)
		#expect(fixture.router.pinnedEngine(form.id) == nil)
	}

	@Test
	internal func swappingToTheEngineAlreadyShowingOnlyPins() async throws {
		let fixture = fixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		#expect(await fixture.router.swap(news.id, to: .chromium))
		#expect(fixture.router.pinnedEngine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)

		// Held in Chromium, a listed site stays there.
		try await fixture.client.command(news.id, .navigate(URL(string: "https://www.netflix.com")!))
		#expect(fixture.router.engine(news.id) == .chromium)
	}

	@Test
	internal func swappingBackCarriesTheSitesWebKitCookiesToChromium() async throws {
		let fixture = fixture()
		let netflix = tab("https://www.netflix.com/browse")
		try await fixture.client.open(netflix)
		let store = fixture.router.pages.dataStore(for: profile, isPrivate: false).httpCookieStore
		let signIn = try #require(HTTPCookie(properties: [
			.domain: ".netflix.com", .path: "/", .name: "NetflixId", .value: "v",
			.secure: "TRUE", .expires: Date.now.addingTimeInterval(3600),
		]))
		let other = try #require(HTTPCookie(properties: [
			.domain: "other.example", .path: "/", .name: "other", .value: "v",
			.expires: Date.now.addingTimeInterval(3600),
		]))
		await store.setCookie(signIn)
		await store.setCookie(other)
		fixture.router.pages.page(netflix.id)?.navigation.url = URL(string: "https://www.netflix.com/browse")

		#expect(await fixture.router.swap(netflix.id, to: .chromium))

		#expect(fixture.router.engine(netflix.id) == .chromium)
		let imported = try #require(fixture.chromium.importedCookies.first)
		#expect(imported.profile == profile)
		#expect(imported.cookies.map(\.name) == ["NetflixId"])
		#expect(imported.cookies.first?.domain == ".netflix.com")
	}

	@Test
	internal func withoutTheSwitchNoCookiesGoBack() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com/browse")
		try await fixture.client.open(netflix)

		#expect(await fixture.router.move(netflix.id, to: .chromium, url: nil))
		#expect(fixture.chromium.importedCookies.isEmpty)
	}

	@Test
	internal func closingTheTabForgetsItsPin() async throws {
		let fixture = fixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		#expect(await fixture.router.swap(news.id, to: .webKit))

		fixture.client.close(news.id)

		#expect(fixture.router.pinnedEngine(news.id) == nil)
		#expect(fixture.router.pages.page(news.id) == nil)
	}
}
