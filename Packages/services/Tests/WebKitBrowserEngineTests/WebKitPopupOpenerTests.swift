import BrowserCore
import BrowserEngineClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A pop-up a WebKit page's script opens keeps `window.opener` (DEV-1365): the tab the app opens
/// for it adopts the view WebKit made, which loads once, and a pop-up that closes itself asks the
/// app to close it.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct WebKitPopupOpenerTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private func tab(
		_ url: URL,
		profile: Profile.ID? = nil
	) -> Tab {
		.init(id: .init(rawValue: UUID()), profileID: profile ?? self.profile, restoration: .init(title: "", url: url))
	}

	private func waitFor(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 250 where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	/// A router whose Chromium client lists the loopback site's pop-ups as allowed, with the site
	/// on the WebKit list.
	private func router(base: URL) async throws -> PageEngineRouter {
		let origin = try #require(SiteSettings.origin(base.absoluteString))
		var client = BrowserEngineClient(status: { .ready })
		client.siteSettings = { _ throws(SiteSettingsFailure) in
			.init(exceptions: [.init(origin: origin, permission: .popups, setting: .allow)])
		}
		let router = PageEngineRouter(
			chromium: client,
			chromiumSurface: .init(attach: { _, _ in }, detach: { _ in }),
			pages: .init(stores: .inMemory)
		)
		router.siteCookies = { _, _, _ in [] }
		var preferences = WebKitPagePreferences()
		preferences.isEnabled = true
		preferences.add(base)
		router.preferences = { preferences }

		// Read before the page loads, so it may open windows from the start.
		_ = await router.sitePermissions.siteSettings(for: profile)
		return router
	}

	@Test
	internal func thePopupsTabAdoptsWebKitsViewAndTheyTalkBothWays() async throws {
		let server = try LoopbackPageServer(pages: [
			"/opener": "<!doctype html><title>opener</title><script>window.child = window.open('/child')</script>",
			"/child": "<!doctype html><title>child</title><script>window.opener.document.title = 'hello from ' + location.pathname</script>",
		])
		let base = try await server.start()
		defer { server.stop() }
		let router = try await router(base: base)
		var opened: [(source: Tab.ID, tab: Tab)] = []
		router.onNewTab = { [profile] source, url, _ in
			opened.append((source, Tab(id: .init(rawValue: UUID()), profileID: profile, restoration: .init(title: "", url: url))))
		}

		let opener = tab(base.appending(path: "opener"))
		try await router.client.open(opener)
		try await waitFor { !opened.isEmpty }
		let popup = try #require(opened.first)
		#expect(popup.source == opener.id)
		try await router.client.open(popup.tab)

		#expect(router.engine(popup.tab.id) == .webKit)
		let openerView = try #require(router.pages.page(opener.id)?.webView)
		try await waitFor { openerView.title == "hello from /child" }

		// The opener holds the pop-up too.
		let childTitle = try await openerView.evaluateJavaScript("window.child.document.title") as? String
		#expect(childTitle == "child")
		#expect(server.requestedPaths.filter { $0 == "/child" }.count == 1)
		router.client.close(popup.tab.id)
		router.client.close(opener.id)
	}

	@Test
	internal func aPopupThatClosesItselfAsksTheAppToCloseItsTab() async throws {
		let server = try LoopbackPageServer(pages: [
			"/opener": "<!doctype html><script>window.open('/child')</script>",
			"/child": "<!doctype html><script>setTimeout(() => window.close(), 100)</script>",
		])
		let base = try await server.start()
		defer { server.stop() }
		let router = try await router(base: base)
		var opened: [Tab] = []
		router.onNewTab = { [profile] _, url, _ in
			opened.append(Tab(id: .init(rawValue: UUID()), profileID: profile, restoration: .init(title: "", url: url)))
		}
		var closeRequests: [Tab.ID] = []
		router.onPageCloseRequest = { closeRequests.append($0) }

		let opener = tab(base.appending(path: "opener"))
		try await router.client.open(opener)
		try await waitFor { !opened.isEmpty }
		try await router.client.open(opened[0])

		try await waitFor { closeRequests == [opened[0].id] }
		router.client.close(opened[0].id)
		router.client.close(opener.id)
	}

	@Test
	internal func aPopupThatClosedItselfBeforeItsTabOpenedAsksOnceAdopted() async throws {
		let server = try LoopbackPageServer(pages: [
			"/opener": "<!doctype html><script>window.open('/child')</script>",
			"/child": "<!doctype html><script>window.close()</script>",
		])
		let base = try await server.start()
		defer { server.stop() }
		let router = try await router(base: base)
		var opened: [Tab] = []
		router.onNewTab = { [profile] _, url, _ in
			opened.append(Tab(id: .init(rawValue: UUID()), profileID: profile, restoration: .init(title: "", url: url)))
		}
		var closeRequests: [Tab.ID] = []
		router.onPageCloseRequest = { closeRequests.append($0) }

		let opener = tab(base.appending(path: "opener"))
		try await router.client.open(opener)
		try await waitFor { !opened.isEmpty && server.requestedPaths.contains("/child") }
		try await Task.sleep(for: .milliseconds(300))
		#expect(closeRequests.isEmpty)

		try await router.client.open(opened[0])

		#expect(closeRequests == [opened[0].id])
		router.client.close(opened[0].id)
		router.client.close(opener.id)
	}

	@Test
	internal func aTabInAnotherProfileDoesntAdoptThePopup() async throws {
		let server = try LoopbackPageServer(pages: [
			"/opener": "<!doctype html><script>window.open('/child')</script>",
			"/child": "<!doctype html><title>child</title>",
		])
		let base = try await server.start()
		defer { server.stop() }
		let router = try await router(base: base)
		router.popupAdoptionLimit = .milliseconds(200)
		var urls: [URL] = []
		router.onNewTab = { _, url, _ in urls.append(url) }

		let opener = tab(base.appending(path: "opener"))
		try await router.client.open(opener)
		try await waitFor { !urls.isEmpty }
		let elsewhere = tab(urls[0], profile: .init(rawValue: UUID()))
		try await router.client.open(elsewhere)

		// Its own page, in its own profile's store, loads the address itself.
		let view = try #require(router.pages.page(elsewhere.id)?.webView)
		#expect(view.configuration.websiteDataStore !== router.pages.page(opener.id)?.webView.configuration.websiteDataStore)
		try await waitFor { view.title == "child" }
		router.client.close(elsewhere.id)
		router.client.close(opener.id)
	}
}
