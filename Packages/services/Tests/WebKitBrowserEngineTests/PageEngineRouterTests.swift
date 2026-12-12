import AppKit
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

@Suite(.serialized)
@MainActor
internal struct PageEngineRouterTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private func tab(_ address: String) -> Tab {
		.init(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: URL(string: address)!)
		)
	}

	@Test
	internal func listedSitesOpenInWebKitAndOthersInChromium() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com/browse")
		let news = tab("https://news.example/")

		try await fixture.client.open(netflix)
		try await fixture.client.open(news)

		#expect(fixture.router.engine(netflix.id) == .webKit)
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.opened == [news.id])
		let snapshot = try #require(fixture.client.snapshot(netflix.id))
		#expect(snapshot.navigation.engine == .webKit)
		// Agents read the page through Arx's own script, bound to its document (DEV-1373).
		#expect(snapshot.documentRevision == fixture.router.pages.page(netflix.id)?.automationDocument)
		#expect(snapshot.nativeProfileID == profile)
		// A tab that never had a Chromium page reads cookies from the profile's store.
		#expect(fixture.cookieReads.map(\.tab) == [nil])
		try await fixture.waitFor { !fixture.changes.isEmpty }
		#expect(fixture.changes == [.init(tabID: netflix.id, engine: .webKit)])
		#expect(fixture.client.unloadTab(netflix.id, .inactive) == .kept)
		#expect(fixture.client.documentType(netflix.id) == .web)
	}

	@Test
	internal func webKitPagesOffKeepsEveryTabInChromium() async throws {
		let fixture = RouterFixture()
		fixture.preferences.isEnabled = false
		let netflix = tab("https://www.netflix.com")

		try await fixture.client.open(netflix)

		#expect(fixture.router.engine(netflix.id) == .chromium)
		#expect(fixture.chromium.opened == [netflix.id])
		#expect(await !fixture.router.move(netflix.id, to: .webKit, url: nil))
	}

	@Test
	internal func typedListedAddressMovesTheChromiumPageAndBackReturns() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		try await fixture.client.command(news.id, .navigate(URL(string: "https://open.spotify.com/album/1")!))

		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(fixture.chromium.permitsClosingAsked == [news.id])
		#expect(fixture.cookieReads.map(\.tab) == [news.id])
		#expect(fixture.chromium.commands.isEmpty)
		#expect(fixture.client.snapshot(news.id)?.navigation.canGoBack == true)

		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.router.engine(news.id) == .chromium }

		#expect(fixture.router.pages.page(news.id) == nil)
		try await fixture.waitFor { fixture.changes.count == 2 }
		#expect(fixture.changes.map(\.engine) == [.webKit, .chromium])
		// The Chromium page closed when the tab moved, and Back opens its address again.
		#expect(fixture.chromium.closed == [news.id])
		try await fixture.waitFor { fixture.chromium.opened.count == 2 }
		#expect(fixture.chromium.openedURLs.last == URL(string: "https://news.example/"))
	}

	@Test
	internal func refusedUnloadKeepsThePageWhereItIs() async throws {
		let fixture = RouterFixture()
		fixture.chromium.permitsClosing = false
		let form = tab("https://form.example/")
		try await fixture.client.open(form)

		try await fixture.client.command(form.id, .navigate(URL(string: "https://www.netflix.com")!))

		#expect(fixture.router.engine(form.id) == .chromium)
		#expect(fixture.chromium.commands.isEmpty)
		#expect(fixture.cookieReads.isEmpty)
	}

	@Test
	internal func typedUnlistedAddressInWebKitGoesBackToChromium() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		#expect(await fixture.router.move(news.id, to: .webKit, url: URL(string: "https://www.netflix.com")!))

		let other = URL(string: "https://other.example/")!
		try await fixture.client.command(news.id, .navigate(other))

		// The Chromium page reopens with its saved history, and goes on to the address from there,
		// so the pages before WebKit stay behind it (DEV-1293).
		#expect(fixture.router.engine(news.id) == .chromium)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		#expect(fixture.chromium.openedURLs.last == news.reopeningURL)
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(other)] }
	}

	@Test
	internal func slowCookiesDontHoldTheMove() async throws {
		let fixture = RouterFixture()
		fixture.router.cookieTimeLimit = .milliseconds(20)
		fixture.router.siteCookies = { _, _, _ in
			try? await Task.sleep(for: .seconds(30))
			return []
		}
		let netflix = tab("https://www.netflix.com")
		let clock = ContinuousClock()
		let start = clock.now

		try await fixture.client.open(netflix)

		#expect(fixture.router.engine(netflix.id) == .webKit)
		#expect(clock.now - start < .seconds(5))
	}

	@Test
	internal func closingEndsBothPagesAndTheEvents() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		let events = fixture.client.events(netflix.id)
		try await fixture.client.open(netflix)

		fixture.client.close(netflix.id)

		#expect(fixture.chromium.closed == [netflix.id])
		#expect(fixture.router.pages.page(netflix.id) == nil)
		#expect(fixture.router.engine(netflix.id) == .chromium)
		var received: [BrowserNavigation] = []
		for await navigation in events { received.append(navigation) }
		#expect(received.allSatisfy { $0.engine == .webKit })
	}

	/// DEV-1312: only a window the page asked for on its own follows a Favorite's link settings.
	@Test
	internal func aNewWindowIsThePagesRequestWithoutModifiersMiddleButtonOrSize() {
		#expect(WebKitPage.isPageRequest(modifiers: [], buttonNumber: 0, isSized: false))
		#expect(WebKitPage.isPageRequest(modifiers: [.capsLock, .function], buttonNumber: 0, isSized: false))
		for modifier in [NSEvent.ModifierFlags.command, .shift, .option, .control] {
			#expect(!WebKitPage.isPageRequest(modifiers: modifier, buttonNumber: 0, isSized: false))
		}
		#expect(!WebKitPage.isPageRequest(modifiers: [], buttonNumber: 2, isSized: false))
		#expect(!WebKitPage.isPageRequest(modifiers: [], buttonNumber: 0, isSized: true))
		// A script's window goes on to `createWebViewWith`, which sees its size; a link's or a
		// form's opens from the navigation policy.
		#expect(WebKitPage.isScriptWindow(.other))
		#expect(!WebKitPage.isScriptWindow(.linkActivated))
		#expect(!WebKitPage.isScriptWindow(.formSubmitted))
	}

	@Test
	internal func popupsFromWebKitOpenInWebKitOnce() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		var opened: [URL] = []
		fixture.router.onNewTab = { _, url, _ in opened.append(url) }
		let help = URL(string: "https://help.example/article")!

		fixture.router.pages.page(netflix.id)?.onNewTab?(help, true)
		let popup = tab(help.absoluteString)
		try await fixture.client.open(popup)
		let again = tab(help.absoluteString)
		try await fixture.client.open(again)

		#expect(opened == [help])
		#expect(fixture.router.engine(popup.id) == .webKit)
		#expect(fixture.router.engine(again.id) == .chromium)
	}

	@Test
	internal func surfaceSwapsTheViewInTheHost() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let host = NSView(frame: .init(x: 0, y: 0, width: 400, height: 300))

		fixture.router.surface.attach(netflix.id, host)

		let view = try #require(fixture.router.pages.page(netflix.id)?.webView)
		#expect(view.superview === host)
		#expect(view.frame == host.bounds)
		#expect(fixture.chromium.detachedHosts.count == 1)

		fixture.router.surface.detach(host)
		#expect(view.superview == nil)
	}

	/// DEV-1433, 3 Dec 2026: a WebKit page coming in with a space transition was blank, as only
	/// Chromium pages were staged. It's staged now, drawing in the window out of sight, counts as
	/// not visible for capture there, and a host takes it from the stage.
	@Test
	internal func aWebKitPageIsStagedAndAHostTakesIt() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let stage = Self.windowHost()

		fixture.router.surface.stage(netflix.id, stage.host)
		let view = try #require(fixture.router.pages.page(netflix.id)?.webView)
		let page = try #require(fixture.router.pages.page(netflix.id))
		#expect(view.superview === stage.host)
		#expect(!fixture.router.isVisibleForCapture(netflix.id, page))

		// The window's host takes it from the stage, in the same window.
		let host = NSView(frame: stage.host.bounds)
		stage.window.contentView?.addSubview(host)
		fixture.router.surface.attach(netflix.id, host)
		#expect(view.superview === host)
		fixture.router.surface.stage(nil, stage.host)
		#expect(view.superview === host)
	}

	/// DEV-1529: a Split View coming in stages each pane on its own stage, in one window. Each
	/// keeps its page; letting one go leaves the other.
	@Test
	internal func eachStageKeepsItsOwnWebKitPage() async throws {
		let fixture = RouterFixture()
		let first = tab("https://www.netflix.com")
		let second = tab("https://www.netflix.com/browse")
		try await fixture.client.open(first)
		try await fixture.client.open(second)
		let leading = Self.windowHost()
		let trailing = NSView(frame: leading.host.bounds)
		leading.window.contentView?.addSubview(trailing)

		fixture.router.surface.stage(first.id, leading.host)
		fixture.router.surface.stage(second.id, trailing)
		let firstView = try #require(fixture.router.pages.page(first.id)?.webView)
		let secondView = try #require(fixture.router.pages.page(second.id)?.webView)
		#expect(firstView.superview === leading.host)
		#expect(secondView.superview === trailing)

		fixture.router.surface.stage(nil, leading.host)
		try await Task.sleep(for: .milliseconds(400))
		#expect(firstView.superview == nil)
		#expect(secondView.superview === trailing, "the other stage's page stays")
	}

	/// Codex review: staged again before it left, a page is drawn in front of the one staged
	/// meanwhile, which is on its way off; neither counts as visible for capture there.
	@Test
	internal func aPageStagedAgainComesToTheFront() async throws {
		let fixture = RouterFixture()
		let first = tab("https://www.netflix.com")
		let second = tab("https://www.netflix.com/browse")
		try await fixture.client.open(first)
		try await fixture.client.open(second)
		let stage = Self.windowHost()

		fixture.router.surface.stage(first.id, stage.host)
		fixture.router.surface.stage(second.id, stage.host)
		fixture.router.surface.stage(first.id, stage.host)
		let firstView = try #require(fixture.router.pages.page(first.id)?.webView)
		let secondView = try #require(fixture.router.pages.page(second.id)?.webView)
		#expect(firstView.superview === stage.host)
		#expect((firstView.layer?.zPosition ?? 0) > (secondView.layer?.zPosition ?? 0))
		for id in [first.id, second.id] {
			let page = try #require(fixture.router.pages.page(id))
			#expect(!fixture.router.isVisibleForCapture(id, page))
		}

		// Codex review: a page leaving the stage for any other, a Chromium page's too, goes behind.
		fixture.router.surface.stage(nil, stage.host)
		#expect((firstView.layer?.zPosition ?? 0) < 0)
	}

	@Test
	internal func aWebKitPageShownInOneWindowStaysThereWhenAnotherAttachesIt() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let first = Self.windowHost()
		let second = Self.windowHost()

		fixture.router.surface.attach(netflix.id, first.host)
		fixture.router.surface.attach(netflix.id, second.host)

		let view = try #require(fixture.router.pages.page(netflix.id)?.webView)
		#expect(view.superview === first.host)
		#expect(second.host.subviews.isEmpty)

		// Once the first window lets go, the second shows it.
		fixture.router.surface.detach(first.host)
		fixture.router.surface.attach(netflix.id, second.host)
		#expect(view.superview === second.host)
	}

	/// DEV-1182: Page PiP floats a WebKit page as it does a Chromium one. Its window lets go of
	/// the page (`release`), the floating window takes the same view, and back again, with no
	/// new page and no reload.
	@Test
	internal func aReleasedWebKitPageFloatsInAnotherWindowAndComesBack() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let tabWindow = Self.windowHost()
		let floating = Self.windowHost()
		fixture.router.surface.attach(netflix.id, tabWindow.host)
		let view = try #require(fixture.router.pages.page(netflix.id)?.webView)
		#expect(view.superview === tabWindow.host)

		// The tab's window lets go first, while its page area is still on screen.
		fixture.router.surface.release(netflix.id)
		#expect(view.superview == nil)

		fixture.router.surface.attach(netflix.id, floating.host)
		#expect(view.superview === floating.host)
		#expect(view.frame == floating.host.bounds)
		#expect(fixture.router.pages.page(netflix.id)?.webView === view)

		// The page area it left goes away later; that takes nothing from the floating window.
		fixture.router.surface.detach(tabWindow.host)
		#expect(view.superview === floating.host)

		// While it floats, the tab's window can't take it back on its own.
		let reopened = Self.windowHost()
		fixture.router.surface.attach(netflix.id, reopened.host)
		#expect(view.superview === floating.host)
		#expect(reopened.host.subviews.isEmpty)

		// Return to Tab: the floating window lets go, and the tab's window shows the same page.
		fixture.router.surface.release(netflix.id)
		fixture.router.surface.detach(floating.host)
		fixture.router.surface.attach(netflix.id, reopened.host)
		#expect(view.superview === reopened.host)
		#expect(fixture.router.engine(netflix.id) == .webKit)
		#expect(fixture.router.pages.page(netflix.id)?.webView === view)
	}

	/// DEV-1182: Page PiP's Close closes the floating WebKit page's tab: the page leaves the
	/// floating window with it, and a late release finds nothing to let go.
	@Test
	internal func closingAFloatingWebKitPageTakesItFromItsWindow() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let floating = Self.windowHost()
		fixture.router.surface.attach(netflix.id, floating.host)
		let view = try #require(fixture.router.pages.page(netflix.id)?.webView)

		fixture.client.close(netflix.id)
		#expect(view.superview == nil)
		#expect(fixture.router.pages.page(netflix.id) == nil)

		fixture.router.surface.release(netflix.id)
		fixture.router.surface.detach(floating.host)
		#expect(floating.host.subviews.isEmpty)
	}

	private static func windowHost() -> (window: NSWindow, host: NSView) {
		let window = NSWindow(
			contentRect: .init(x: 0, y: 0, width: 400, height: 300),
			styleMask: [.titled],
			backing: .buffered,
			defer: true
		)
		window.isReleasedWhenClosed = false
		let host = NSView(frame: .init(x: 0, y: 0, width: 400, height: 300))
		window.contentView?.addSubview(host)
		return (window, host)
	}

	@Test
	internal func aMoveThatWaitedForCookiesGivesWayToANewerNavigation() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		fixture.router.siteCookies = { _, _, _ in
			try? await Task.sleep(for: .milliseconds(200))
			return []
		}

		async let moved = fixture.router.move(news.id, to: .webKit, url: URL(string: "https://www.netflix.com")!)
		try await Task.sleep(for: .milliseconds(50))
		try await fixture.client.command(news.id, .navigate(URL(string: "https://elsewhere.example")!))

		#expect(await !moved)
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.closed.isEmpty)
	}

	@Test
	internal func authorizedClosesNeedTheCurrentRevision() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let close = try #require(fixture.client.closeAuthorized)
		let revision = try #require(fixture.client.snapshot(netflix.id)?.revision)

		await #expect(throws: AutomationFailure.staleTarget) {
			try await close(netflix.id, revision &+ 1, { true }, {})
		}
		var closed = false
		#expect(try await close(netflix.id, revision, { true }, { closed = true }))
		#expect(closed)
	}

	@Test
	internal func clearingDataTypesFollowTheKinds() async throws {
		let cookies = WebKitPages.dataTypes([.cookies])
		let cache = WebKitPages.dataTypes([.cache])
		#expect(cookies.contains(WKWebsiteDataTypeCookies))
		#expect(!cookies.contains(WKWebsiteDataTypeDiskCache))
		#expect(cache == [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache])
		#expect(WebKitPages.dataTypes([.history, .downloads]).isEmpty)
	}

	@Test
	internal func aPinnedTabLeavingWebKitOpensTheTypedAddress() async throws {
		let fixture = RouterFixture()
		var pinned = tab("https://www.netflix.com/browse")
		pinned.savedDestination = .init(title: "Netflix", url: URL(string: "https://www.netflix.com/browse")!)
		try await fixture.client.open(pinned)
		let other = URL(string: "https://other.example/")!

		try await fixture.client.command(pinned.id, .navigate(other))

		try await fixture.waitFor { fixture.chromium.openedURLs.last == other }
		#expect(fixture.router.engine(pinned.id) == .chromium)
	}

	@Test
	internal func authorizedHistoryCommandsReachWebKitPages() async throws {
		let fixture = RouterFixture()
		let netflix = tab("https://www.netflix.com")
		try await fixture.client.open(netflix)
		let revision = try #require(fixture.client.snapshot(netflix.id)?.revision)

		try await fixture.client.commandAuthorized(netflix.id, revision, .reload, { true })
		await #expect(throws: AutomationFailure.staleTarget) {
			try await fixture.client.commandAuthorized(netflix.id, revision &+ 99, .reload, { true })
		}
		await #expect(throws: AutomationFailure.denied) {
			try await fixture.client.commandAuthorized(netflix.id, revision, .reload, { false })
		}
		await #expect(throws: BrowserEngineClient.Failure.self) {
			try await fixture.client.commandAuthorized(netflix.id, revision, .openDeveloperTools, { true })
		}
	}

	// MARK: - History across engines (DEV-1293)

	@Test
	internal func forwardFromTheChromiumPageBackReopenedShowsTheWebKitPageAgain() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)

		// The site menu's Open in WebKit, or the fallback prompt.
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		// The WebKit page's history list ends at the Chromium page it came from.
		let webKit = try #require(fixture.client.snapshot(news.id)?.navigation)
		#expect(webKit.history.first?.id == SharedHistory.behindID)
		#expect(webKit.history.first?.url == news.reopeningURL)

		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)

		// Forward is enabled on the Chromium page, and the history list has the WebKit page.
		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoForward == true }
		let chromium = try #require(fixture.client.snapshot(news.id)?.navigation)
		#expect(chromium.history.last?.id == SharedHistory.aheadID)
		#expect(chromium.history.last?.url == netflix)

		try await fixture.client.command(news.id, .forward)
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.chromium.commands.isEmpty)
		#expect(fixture.router.pages.page(news.id)?.sharedBehind.isEmpty == false)
	}

	@Test
	internal func forwardWorksWhenTheReopenedPageLostItsHistory() async throws {
		let fixture = RouterFixture()
		let home = tab("https://www.spotify.com/")
		let homeURL = URL(string: "https://www.spotify.com/")!
		let player = URL(string: "https://open.spotify.com/track/1")!
		try await fixture.client.open(home)
		fixture.chromium.show(home.id, player, back: [homeURL])
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }

		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }

		// A private window keeps no saved history: a fresh page at the player opens the page
		// before, and Chromium has nothing ahead of it.
		fixture.chromium.show(home.id, player)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(homeURL)] }
		fixture.chromium.show(home.id, homeURL, back: [player], entryID: 1)

		try await fixture.waitFor { fixture.client.snapshot(home.id)?.navigation.canGoForward == true }
		try await fixture.client.command(home.id, .forward)
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }
		#expect(fixture.chromium.commands == [.navigate(homeURL)])
	}

	@Test
	internal func forwardFromThePageBeforeAFollowedSiteShowsTheWebKitPageWithoutLoadingItInChromium() async throws {
		let fixture = RouterFixture()
		let home = tab("https://www.spotify.com/")
		let homeURL = URL(string: "https://www.spotify.com/")!
		let player = URL(string: "https://open.spotify.com/track/1")!
		try await fixture.client.open(home)
		fixture.chromium.show(home.id, player, back: [homeURL])
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }

		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(home.id, player, back: [homeURL])
		try await fixture.waitFor { fixture.chromium.commands == [.back] }

		// Chromium's own history still has the player ahead.
		fixture.chromium.show(home.id, homeURL, entryID: -1, forward: [player])

		try await fixture.waitFor {
			fixture.client.snapshot(home.id)?.navigation.history.last?.id == SharedHistory.aheadID
		}
		try await fixture.client.command(home.id, .forward)
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }
		#expect(fixture.chromium.commands == [.back])
		// Back from the WebKit page returns to the page before the player, not to the player.
		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 3 }
		#expect(fixture.chromium.openedURLs.last == homeURL)
	}

	@Test
	internal func chromiumReachingTheFollowedSitesEntryAgainShowsTheWebKitPage() async throws {
		let fixture = RouterFixture()
		let home = tab("https://www.spotify.com/")
		let homeURL = URL(string: "https://www.spotify.com/")!
		let player = URL(string: "https://open.spotify.com/track/1")!
		try await fixture.client.open(home)
		fixture.chromium.show(home.id, player, back: [homeURL])
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }
		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(home.id, player, back: [homeURL])
		try await fixture.waitFor { fixture.chromium.commands == [.back] }
		fixture.chromium.show(home.id, homeURL, entryID: -1, forward: [player])
		try await fixture.waitFor { fixture.client.snapshot(home.id)?.navigation.canGoForward == true }

		// Chromium's own swipe goes forward to the player's entry.
		fixture.chromium.traverse(home.id, to: player, back: [homeURL])

		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }
		#expect(fixture.router.pages.page(home.id)?.sharedBehind.isEmpty == false)
	}

	@Test
	internal func backFromTheChromiumPageATypedAddressOpenedShowsTheWebKitPageAgain() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		let other = URL(string: "https://other.example/")!
		try await fixture.client.open(news)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))

		try await fixture.client.command(news.id, .navigate(other))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(other)] }
		fixture.chromium.show(news.id, other, back: [news.reopeningURL], entryID: 1)

		// Back is enabled on the Chromium page, and the history list has the WebKit page between
		// the two Chromium pages.
		try await fixture.waitFor {
			fixture.client.snapshot(news.id)?.navigation.history.map(\.id) == [0, SharedHistory.behindID, 1]
		}
		let chromium = try #require(fixture.client.snapshot(news.id)?.navigation)
		#expect(chromium.canGoBack)
		#expect(chromium.history.map(\.url) == [news.reopeningURL, netflix, other])

		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.chromium.commands == [.navigate(other)])

		// Forward from the WebKit page returns to the Chromium page, by the list and the swipe too,
		// and Back reaches the page before it.
		let webKit = try #require(fixture.client.snapshot(news.id)?.navigation)
		#expect(webKit.canGoForward)
		#expect(webKit.canGoBack)
		#expect(webKit.history.last?.id == SharedHistory.aheadID)
		#expect(webKit.history.last?.url == other)
		#expect(webKit.history.first?.id == SharedHistory.behindID)
		#expect(webKit.history.first?.url == news.reopeningURL)
		let page = try #require(fixture.router.pages.page(news.id))
		#expect(page.swipeEntries(.forward).last?.navigation == .shared(SharedHistory.aheadID))

		try await fixture.client.command(news.id, .forward)
		try await fixture.waitFor { fixture.router.engine(news.id) == .chromium }
		try await fixture.waitFor { fixture.chromium.openedURLs.last == other }
		fixture.chromium.show(news.id, other, back: [news.reopeningURL], entryID: 1)
		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoBack == true }
		#expect(fixture.chromium.commands == [.navigate(other)])
	}

	@Test
	internal func aJumpToWebKitFromALaterChromiumEntryComesForwardToTheEntryBesideIt() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		let first = URL(string: "https://other.example/")!
		let second = URL(string: "https://other.example/story")!
		try await fixture.client.open(news)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .navigate(first))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(first)] }
		fixture.chromium.show(news.id, first, back: [news.reopeningURL], entryID: 1)

		// The router has seen the first page: the page's own swipe heard of the WebKit page behind.
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id]?.back == true }
		fixture.chromium.show(news.id, second, back: [news.reopeningURL, first], entryID: 2)
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id]?.back == false }

		// The history list jumps from the second Chromium page straight to the WebKit page.
		try await fixture.client.command(news.id, .historyEntry(SharedHistory.behindID))
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		let webKit = try #require(fixture.client.snapshot(news.id)?.navigation)
		#expect(webKit.history.filter { SharedHistory.aheadIndex($0.id) != nil }.map(\.url) == [first, second])
		#expect(webKit.history.first?.url == news.reopeningURL)

		// Forward reopens the Chromium page where it was and steps back to the first page.
		try await fixture.client.command(news.id, .forward)
		try await fixture.waitFor { fixture.chromium.openedURLs.last == second }
		fixture.chromium.show(news.id, second, back: [news.reopeningURL, first], entryID: 2)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(first), .back] }
		fixture.chromium.show(news.id, first, back: [news.reopeningURL], entryID: 1, forward: [second])
		try await fixture.waitFor {
			fixture.client.snapshot(news.id)?.navigation.history.map(\.id) == [0, SharedHistory.behindID, 1, 2]
		}
	}

	@Test
	internal func aJumpToWebKitFromAnEarlierChromiumEntryComesBackToTheEntryBesideIt() async throws {
		let fixture = RouterFixture()
		let first = URL(string: "https://news.example/")!
		let second = URL(string: "https://news.example/story")!
		let news = tab(second.absoluteString)
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, second, back: [first])
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, second, back: [first])
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id]?.forward == true }

		// Back within Chromium, then the history list jumps forward past the second page to WebKit.
		fixture.chromium.show(news.id, first, entryID: -1, forward: [second])
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id]?.forward == false }

		try await fixture.client.command(news.id, .historyEntry(SharedHistory.aheadID))
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		let webKit = try #require(fixture.client.snapshot(news.id)?.navigation)
		#expect(webKit.history.filter { SharedHistory.behindIndex($0.id) != nil }.map(\.url) == [first, second])

		// Back reopens the Chromium page where it was and steps forward to the second page.
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.last == first }
		fixture.chromium.show(news.id, first, entryID: -1, forward: [second])
		try await fixture.waitFor { fixture.chromium.commands == [.historyEntry(0)] }
	}

	@Test
	internal func theHistoryListAndAuthorizedCommandsCrossToWebKit() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoForward == true }
		let revision = try #require(fixture.client.snapshot(news.id)?.revision)

		await #expect(throws: AutomationFailure.staleTarget) {
			try await fixture.client.commandAuthorized(news.id, revision &+ 1, .historyEntry(SharedHistory.aheadID), { true })
		}
		try await fixture.client.commandAuthorized(news.id, revision, .historyEntry(SharedHistory.aheadID), { true })

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.chromium.commands.isEmpty)
	}

	@Test
	internal func aGrantWithdrawnWhileTheCrossingWaitsKeepsTheChromiumPage() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoForward == true }
		let revision = try #require(fixture.client.snapshot(news.id)?.revision)

		// The page takes a moment to say it may close, and the grant ends meanwhile.
		fixture.chromium.closingAnswerDelay = .milliseconds(100)
		var allowed = true
		Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(30))
			allowed = false
		}

		await #expect(throws: AutomationFailure.denied) {
			try await fixture.client.commandAuthorized(news.id, revision, .forward, { allowed })
		}
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.closed == [news.id])
	}

	@Test
	internal func chromiumsOwnSwipeHearsOfTheWebKitPageAndCrossesToIt() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)

		// The engine's swipe on the Chromium page offers Forward, which its history lacks.
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id].map { !$0.back && $0.forward } == true }

		// A swipe back has nowhere to go across engines.
		fixture.router.sharedHistorySwiped(news.id, forward: false)
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)

		fixture.router.sharedHistorySwiped(news.id, forward: true)
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.chromium.commands.isEmpty)
	}

	@Test
	internal func aNewPageFromTheChromiumPageDropsTheWebKitPageAhead() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoForward == true }

		// A link from the reopened page replaces what was ahead of it.
		fixture.chromium.show(news.id, URL(string: "https://news.example/story")!, back: [news.reopeningURL], entryID: 1)

		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoForward == false }
		try await fixture.client.command(news.id, .forward)
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.commands == [.forward])
	}

	// MARK: - The whole history across engines (DEV-1293)

	@Test
	internal func aWebKitPageListsAndReachesEveryChromiumPageBeforeIt() async throws {
		let fixture = RouterFixture()
		let a = URL(string: "https://a.example/")!
		let b = URL(string: "https://b.example/")!
		let c = URL(string: "https://c.example/")!
		let spotify = URL(string: "https://open.spotify.com/album/1")!
		let tab = tab(c.absoluteString)
		try await fixture.client.open(tab)
		fixture.chromium.show(tab.id, c, back: [a, b])
		try await fixture.client.command(tab.id, .navigate(spotify))
		#expect(fixture.router.engine(tab.id) == .webKit)

		// Every Chromium page is in the WebKit page's history list and swipe, in order.
		let webKit = try #require(fixture.client.snapshot(tab.id)?.navigation)
		let behind = webKit.history.filter { SharedHistory.behindIndex($0.id) != nil }
		#expect(behind.map(\.url) == [a, b, c])
		#expect(behind.map(\.id) == [SharedHistory.behindID - 2, SharedHistory.behindID - 1, SharedHistory.behindID])
		let page = try #require(fixture.router.pages.page(tab.id))
		#expect(page.swipeEntries(.back).map(\.url) == [c, b, a])

		// The list jumps three entries back: Chromium reopens where it was and steps to a.
		try await fixture.client.command(tab.id, .historyEntry(SharedHistory.behindID - 2))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		#expect(fixture.chromium.openedURLs.last == c)
		fixture.chromium.show(tab.id, c, back: [a, b])
		try await fixture.waitFor { fixture.chromium.commands == [.historyEntry(-2)] }
		fixture.chromium.show(tab.id, a, entryID: -2, forward: [b, c])

		// b and c stay between, with the WebKit page after them.
		try await fixture.waitFor { fixture.client.snapshot(tab.id)?.navigation.history.map(\.url) == [a, b, c, spotify] }
		#expect(fixture.client.snapshot(tab.id)?.navigation.history.last?.id == SharedHistory.aheadID)

		// Forward is Chromium's own, to b; the list reaches the WebKit page again.
		try await fixture.client.command(tab.id, .forward)
		#expect(fixture.chromium.commands == [.historyEntry(-2), .forward])
		try await fixture.client.command(tab.id, .historyEntry(SharedHistory.aheadID))
		try await fixture.waitFor { fixture.router.engine(tab.id) == .webKit }
		#expect(fixture.router.pages.page(tab.id)?.swipeEntries(.back).map(\.url) == [c, b, a])
	}

	@Test
	internal func aChromiumPageListsAndReachesTheWebKitPageAndEveryPageAroundIt() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		let x = URL(string: "https://x.example/")!
		let y = URL(string: "https://y.example/")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .navigate(x))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(x)] }
		fixture.chromium.show(news.id, x, back: [news.reopeningURL], entryID: 1)
		fixture.chromium.show(news.id, y, back: [news.reopeningURL, x], entryID: 2)

		// News, the WebKit page, x, then y: Back from y is Chromium's own.
		try await fixture.waitFor {
			fixture.client.snapshot(news.id)?.navigation.history.map(\.id) == [0, SharedHistory.behindID, 1, 2]
		}
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id].map { !$0.back && !$0.forward } ?? true }

		// The list jumps from y to the WebKit page, which lists both sides.
		try await fixture.client.command(news.id, .historyEntry(SharedHistory.behindID))
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		let page = try #require(fixture.router.pages.page(news.id))
		#expect(page.sharedBehind.map(\.url) == [news.reopeningURL])
		#expect(page.sharedAhead.map(\.url) == [x, y])
		#expect(page.swipeEntries(.forward).map(\.navigation) == [
			.shared(SharedHistory.aheadID),
			.shared(SharedHistory.aheadID + 1),
		])

		// Two entries ahead: Chromium reopens at y, where it was, with x between.
		page.goToEntry(SharedHistory.aheadID + 1)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 3 }
		#expect(fixture.chromium.openedURLs.last == y)
		fixture.chromium.show(news.id, y, back: [news.reopeningURL, x], entryID: 2)
		try await fixture.waitFor {
			fixture.client.snapshot(news.id)?.navigation.history.map(\.url) == [news.reopeningURL, netflix, x, y]
		}
		#expect(fixture.chromium.commands == [.navigate(x)])

		// Back within Chromium to x; from there Chromium's own swipe crosses to the WebKit page.
		fixture.chromium.show(news.id, x, back: [news.reopeningURL], entryID: 1, forward: [y])
		try await fixture.waitFor { fixture.chromium.sharedHistory[news.id]?.back == true }
		fixture.router.sharedHistorySwiped(news.id, forward: false)
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
	}

	@Test
	internal func twoWebKitPagesInOneTabReachEachOther() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let netflix = URL(string: "https://www.netflix.com/title/1")!
		let spotify = URL(string: "https://open.spotify.com/album/1")!
		let x = URL(string: "https://x.example/")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: netflix))
		try await fixture.client.command(news.id, .navigate(x))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(x)] }
		fixture.chromium.show(news.id, x, back: [news.reopeningURL], entryID: 1)
		try await fixture.waitFor { fixture.client.snapshot(news.id)?.navigation.canGoBack == true }
		try await fixture.client.command(news.id, .navigate(spotify))
		#expect(fixture.router.engine(news.id) == .webKit)

		// The second WebKit page lists x, the first one and news, nearest first.
		let second = try #require(fixture.router.pages.page(news.id))
		#expect(second.sharedBehind.map(\.url) == [x, netflix, news.reopeningURL])

		// The list goes straight to the first WebKit page, which has the rest on either side.
		try await fixture.client.command(news.id, .historyEntry(SharedHistory.behindID - 1))
		try await fixture.waitFor { fixture.router.pages.page(news.id).map { $0 !== second } ?? false }
		let first = try #require(fixture.router.pages.page(news.id))
		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(first.sharedBehind.map(\.url) == [news.reopeningURL])
		#expect(first.sharedAhead.map(\.url) == [x, spotify])

		// Forward twice over: the second WebKit page again, past x.
		first.goToEntry(SharedHistory.aheadID + 1)
		try await fixture.waitFor { fixture.router.pages.page(news.id).map { $0 !== first } ?? false }
		#expect(fixture.router.pages.page(news.id)?.sharedBehind.map(\.url) == [x, netflix, news.reopeningURL])

		// Back reaches x in Chromium, reopened where it was.
		try await fixture.client.command(news.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 3 }
		#expect(fixture.chromium.openedURLs.last == x)
	}

	/// Max's path (DEV-1368): Chromium, WebKit, Chromium, Chromium, WebKit, WebKit, Chromium. From
	/// every position, the list has all seven entries in order; Back walks to the start, Forward to
	/// the end, and jumps land in the middle of each engine's stretches with the rest intact. The
	/// WebKit entries are real pages on a loopback server the list sends to WebKit.
	@Test
	internal func aPathThatSwitchesEnginesSeveralTimesKeepsEveryEntry() async throws {
		let server = try LoopbackPageServer(pages: [
			"/w1": "<!doctype html><title>w1</title>",
			"/w2": "<!doctype html><title>w2</title>",
			"/w3": "<!doctype html><title>w3</title>",
		])
		let base = try await server.start()
		defer { server.stop() }

		let fixture = RouterFixture()
		fixture.preferences.isEnabled = true
		fixture.preferences.add(base)
		let c1 = URL(string: "https://c1.example/")!
		let x = URL(string: "https://x.example/")!
		let y = URL(string: "https://y.example/")!
		let z = URL(string: "https://z.example/")!
		let w1 = base.appending(path: "w1")
		let w2 = base.appending(path: "w2")
		let w3 = base.appending(path: "w3")
		let path = [c1, w1, x, y, w2, w3, z]
		let tab = tab(c1.absoluteString)
		let id = tab.id

		func list() -> [URL] {
			fixture.client.snapshot(id)?.navigation.history.map(\.url) ?? []
		}

		func current() -> URL? {
			fixture.client.snapshot(id)?.navigation.history.first(where: \.isCurrent)?.url
		}

		/// The tab shows `url` in WebKit, loaded, with the whole path listed around it.
		func inWebKit(_ url: URL) async throws {
			try await fixture.waitFor {
				fixture.router.engine(id) == .webKit
					&& fixture.router.pages.page(id)?.webView.isLoading == false
					&& current() == url
					&& list() == path
			}
		}

		/// The tab shows `url` in Chromium with the whole path listed around it.
		func inChromium(_ url: URL) async throws {
			try await fixture.waitFor { fixture.router.engine(id) == .chromium && current() == url && list() == path }
		}

		/// Chromium's page at `url`, the entry at `index` of c1, x, y, z.
		func chromiumShows(_ index: Int) {
			let pages = [c1, x, y, z]
			fixture.chromium.show(id, pages[index], back: Array(pages[..<index]), entryID: index, forward: Array(pages[(index + 1)...]))
		}

		/// Chromium reopened at its saved entry `saved`, and the router stepped with `command`.
		func reopened(at saved: Int, then command: BrowserEngineClient.Command?) async throws {
			let opened = fixture.chromium.openedURLs.count
			try await fixture.waitFor { fixture.chromium.openedURLs.count == opened + 1 || fixture.chromium.openedURLs.count > opened }
			chromiumShows(saved)
			if let command { try await fixture.waitFor { fixture.chromium.commands.last == command } }
		}

		// C: c1.
		try await fixture.client.open(tab)
		fixture.chromium.show(id, c1)

		// W: w1, typed.
		try await fixture.client.command(id, .navigate(w1))
		try await fixture.waitFor { fixture.router.pages.page(id)?.navigation.url == w1 && fixture.router.pages.page(id)?.webView.isLoading == false }

		// C, C: x typed in WebKit, then y in Chromium.
		try await fixture.client.command(id, .navigate(x))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.show(id, c1)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(x)] }
		fixture.chromium.show(id, x, back: [c1], entryID: 1)
		fixture.chromium.show(id, y, back: [c1, x], entryID: 2)

		// W, W: w2 typed in Chromium, then w3 in the same WebKit page.
		try await fixture.waitFor { current() == y }
		try await fixture.client.command(id, .navigate(w2))
		try await fixture.waitFor { fixture.router.pages.page(id)?.navigation.url == w2 && fixture.router.pages.page(id)?.webView.isLoading == false }
		try await fixture.client.command(id, .navigate(w3))
		try await fixture.waitFor { fixture.router.pages.page(id)?.navigation.url == w3 && fixture.router.pages.page(id)?.webView.isLoading == false }

		// C: z typed in WebKit; Chromium reopens at y and goes on to it.
		try await fixture.client.command(id, .navigate(z))
		try await reopened(at: 2, then: .navigate(z))
		chromiumShows(3)
		try await inChromium(z)

		// Back to the start, one entry at a time.
		try await fixture.client.command(id, .back)
		try await inWebKit(w3)
		try await fixture.client.command(id, .back)
		try await inWebKit(w2)
		try await fixture.client.command(id, .back)
		try await reopened(at: 3, then: .back)
		chromiumShows(2)
		try await inChromium(y)
		try await fixture.client.command(id, .back)
		#expect(fixture.chromium.commands.last == .back)
		chromiumShows(1)
		try await inChromium(x)
		try await fixture.client.command(id, .back)
		try await inWebKit(w1)
		try await fixture.client.command(id, .back)
		try await reopened(at: 1, then: .back)
		chromiumShows(0)
		try await inChromium(c1)
		#expect(fixture.client.snapshot(id)?.navigation.canGoBack == false)

		// Forward to the end.
		try await fixture.client.command(id, .forward)
		try await inWebKit(w1)
		try await fixture.client.command(id, .forward)
		try await reopened(at: 0, then: .historyEntry(1))
		chromiumShows(1)
		try await inChromium(x)
		try await fixture.client.command(id, .forward)
		#expect(fixture.chromium.commands.last == .forward)
		chromiumShows(2)
		try await inChromium(y)
		try await fixture.client.command(id, .forward)
		try await inWebKit(w2)

		// The swipe's lists from there go through every entry each way, nearest first.
		let middle = try #require(fixture.router.pages.page(id))
		#expect(middle.swipeEntries(.back).map(\.url) == [y, x, w1, c1])
		#expect(middle.swipeEntries(.forward).map(\.url) == [w3, z])
		try await fixture.client.command(id, .forward)
		try await inWebKit(w3)
		try await fixture.client.command(id, .forward)
		try await reopened(at: 2, then: .historyEntry(3))
		chromiumShows(3)
		try await inChromium(z)
		#expect(fixture.client.snapshot(id)?.navigation.canGoForward == false)

		/// The id the list gives `url` now.
		func entry(_ url: URL) throws -> Int {
			try #require(fixture.client.snapshot(id)?.navigation.history.first { $0.url == url }).id
		}

		// Jumps: from z to w2, the middle WebKit stretch's first entry.
		try await fixture.client.command(id, .historyEntry(entry(w2)))
		try await inWebKit(w2)

		// From w2 to x, the middle Chromium stretch's first entry, two Chromium entries away.
		try await fixture.client.command(id, .historyEntry(entry(x)))
		try await reopened(at: 3, then: .historyEntry(1))
		chromiumShows(1)
		try await inChromium(x)

		// From x to w3, the second entry of the second WebKit page.
		try await fixture.client.command(id, .historyEntry(entry(w3)))
		try await inWebKit(w3)

		// From w3 back to w1, the first WebKit page, past both Chromium stretches' entries.
		try await fixture.client.command(id, .historyEntry(entry(w1)))
		try await inWebKit(w1)

		// And from w1 to y, the middle Chromium stretch's second entry.
		try await fixture.client.command(id, .historyEntry(entry(y)))
		try await reopened(at: 1, then: .historyEntry(2))
		chromiumShows(2)
		try await inChromium(y)
	}

	@Test
	internal func openInChromiumKeepsThePagesBeforeAndTheSiteInChromium() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		let player = URL(string: "https://open.spotify.com/album/1")!
		try await fixture.client.open(news)
		fixture.chromium.show(news.id, news.reopeningURL)
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))

		// The site menu's Open in Chromium: the saved history reopens and goes on to the player.
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		#expect(fixture.chromium.openedURLs.last == news.reopeningURL)
		fixture.chromium.show(news.id, news.reopeningURL)
		try await fixture.waitFor { fixture.chromium.commands == [.navigate(player)] }

		// The listed site stays in Chromium, after news and the WebKit page.
		fixture.chromium.show(news.id, player, back: [news.reopeningURL], entryID: 1)
		try await fixture.waitFor {
			fixture.client.snapshot(news.id)?.navigation.history.map(\.id) == [0, SharedHistory.behindID, 1]
		}
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)
	}

	// MARK: - Listed sites reached in Chromium (DEV-1000)

	@Test
	internal func aChromiumPageReachingAListedSiteMovesAndBackReturnsToThePageBefore() async throws {
		let fixture = RouterFixture()
		let home = tab("https://www.spotify.com/")
		try await fixture.client.open(home)
		let player = URL(string: "https://open.spotify.com/track/1")!

		// A link within spotify.com, which isn't a cross-site click, commits the player.
		fixture.chromium.show(home.id, player, back: [URL(string: "https://www.spotify.com/")!])

		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }
		#expect(fixture.chromium.permitsClosingAsked == [home.id])
		#expect(fixture.cookieReads.map(\.tab) == [home.id])
		#expect(fixture.cookieReads.map(\.url) == [player])
		#expect(fixture.chromium.closed == [home.id])

		// Back reopens Chromium at the player, where its saved history ends, and steps back
		// once the page reports it, so the history before and after stays.
		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.router.engine(home.id) == .chromium }
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		#expect(fixture.chromium.openedURLs.last == player)
		fixture.chromium.show(home.id, player, back: [URL(string: "https://www.spotify.com/")!])
		try await fixture.waitFor { fixture.chromium.commands == [.back] }
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(home.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked == [home.id])
	}

	@Test
	internal func backWithoutSavedHistoryOpensThePageBefore() async throws {
		let fixture = RouterFixture()
		let home = tab("https://www.spotify.com/")
		try await fixture.client.open(home)
		let player = URL(string: "https://open.spotify.com/track/1")!
		fixture.chromium.show(home.id, player, back: [URL(string: "https://www.spotify.com/")!])
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }

		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }

		// A fresh page at the player: nothing to go back to, so it opens the page before.
		fixture.chromium.show(home.id, player)

		try await fixture.waitFor { fixture.chromium.commands == [.navigate(URL(string: "https://www.spotify.com/")!)] }
	}

	@Test
	internal func aListedSiteThatAsksForProtectedMediaMovesWithoutAPrompt() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let video = tab("https://video.example/")
		try await fixture.client.open(video)

		// The Chromium page reached the player without an event the router followed.
		let player = URL(string: "https://open.spotify.com/album/1")!
		fixture.chromium.commit(news.id, player)
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))
		fixture.router.protectedMediaRequested(.init(tabID: video.id, profileID: profile, url: video.reopeningURL))

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		try await fixture.waitFor { !forwarded.urls.isEmpty }
		#expect(forwarded.urls == [video.reopeningURL])
		#expect(fixture.router.engine(video.id) == .chromium)
		// No page before the player in this tab: Back from WebKit has nowhere to go.
		#expect(fixture.client.snapshot(news.id)?.navigation.canGoBack == false)
	}

	@Test
	internal func aPageShownInChromiumAtAListedSiteStaysUntilItLeaves() async throws {
		let fixture = RouterFixture()

		// A site the person listed: its protected media may play in Chromium some other way.
		fixture.preferences.sites.append("video.example")
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let player = URL(string: "https://video.example/watch/1")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == player }
		let asked = fixture.chromium.permitsClosingAsked.count

		fixture.chromium.show(news.id, player)
		fixture.chromium.show(news.id, URL(string: "https://video.example/watch/2")!)
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))

		// Its failed video goes to the app, which asks (DEV-1188).
		try await fixture.waitFor { forwarded.urls == [player] }
		try await Task.sleep(for: .milliseconds(100))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.count == asked)

		// Leaving the site ends it; coming back follows the list again.
		fixture.chromium.show(news.id, URL(string: "https://elsewhere.example/")!)
		fixture.chromium.show(news.id, player)
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
	}

	/// DEV-1188: a move back to Chromium opens a new page, which shows Chromium's initial
	/// about:blank before the site's entry, as the overnight webkit-fallback smoke saw: the page
	/// address with no history, about:blank as entry 798, then the site as entry 800. That isn't
	/// leaving the site: the page stays kept, and its failed video goes to the app. Once it has
	/// shown the site, about:blank is leaving it.
	@Test(arguments: [true, false])
	internal func aReopenedPagesInitialBlankEntryDoesntEndTheKeeping(blankIsLoading: Bool) async throws {
		let fixture = RouterFixture()

		// A site the person added, as the smoke's loopback one is.
		fixture.preferences.sites.append("video.example")
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let player = URL(string: "https://video.example/watch/1")!
		let blank = URL(string: "about:blank")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == player }

		fixture.chromium.opening(news.id, player)
		if blankIsLoading {
			fixture.chromium.traverse(news.id, to: blank, back: [], entryID: 798)
		} else {
			fixture.chromium.show(news.id, blank, entryID: 798)
		}
		fixture.chromium.show(news.id, player, entryID: 800)
		try await Task.sleep(for: .milliseconds(100))
		#expect(fixture.router.engine(news.id) == .chromium)

		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))
		try await fixture.waitFor { forwarded.urls == [player] }
		try await Task.sleep(for: .milliseconds(100))
		#expect(fixture.router.engine(news.id) == .chromium)

		// Shown at the site, the page leaves it for about:blank like any other page.
		fixture.chromium.show(news.id, blank, back: [player], entryID: 801)
		fixture.chromium.show(news.id, player, back: [player, blank], entryID: 802)
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
	}

	/// DEV-1188: Open in WebKit lists the site, then moves the page, and the router, seeing the
	/// page at a site it now lists, follows it too. Both ask the page to close while it answers;
	/// they hear one answer, and the newer move goes ahead. Before, Chromium refused the second
	/// question, the follow kept the page in Chromium as one that refused to leave, and the
	/// person's move lost to the follow's: the overnight webkit-fallback smoke's intermittent
	/// "The page did not move to WebKit".
	@Test
	internal func openInWebKitAndTheRoutersFollowMoveThePage() async throws {
		let fixture = RouterFixture()
		fixture.chromium.closingAnswerDelay = .milliseconds(100)
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://video.example/watch/1")!
		fixture.chromium.show(news.id, player, back: [news.reopeningURL])
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)

		fixture.preferences.sites.append("video.example")
		async let moved = fixture.router.move(news.id, to: .webKit, url: player)

		// The page reports again, its title for one, while the move asks it to close.
		try await Task.sleep(for: .milliseconds(20))
		fixture.chromium.show(news.id, player, back: [news.reopeningURL])
		_ = await moved

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		try await Task.sleep(for: .milliseconds(200))
		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(fixture.cookieReads.map(\.url) == [player])
	}

	/// The page reports the listed site again after a move to WebKit has its answer and is
	/// reading the cookies. The router follows that move rather than starting one of its own,
	/// which took over, asked the page to close a second time and read the cookies again: on CI's
	/// loaded runner on 5 Dec, the report above came that late.
	@Test
	internal func aReportWhileAMoveReadsTheCookiesStartsNoOtherMove() async throws {
		let fixture = RouterFixture()
		fixture.chromium.closingAnswerDelay = .milliseconds(100)
		fixture.router.siteCookies = { [weak fixture] profile, tab, url in
			fixture?.cookieReads.append((profile, tab, url))
			try? await Task.sleep(for: .milliseconds(200))
			return []
		}
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://video.example/watch/1")!
		fixture.chromium.show(news.id, player, back: [news.reopeningURL])
		try await Task.sleep(for: .milliseconds(50))
		fixture.preferences.sites.append("video.example")
		async let moved = fixture.router.move(news.id, to: .webKit, url: player)
		try await fixture.waitFor { !fixture.cookieReads.isEmpty }
		fixture.chromium.show(news.id, player, back: [news.reopeningURL])
		_ = await moved
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		try await Task.sleep(for: .milliseconds(600))
		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(fixture.cookieReads.map(\.url) == [player])
		#expect(fixture.chromium.permitsClosingAsked == [news.id])
	}

	/// DEV-1188: Netflix's video plays only in WebKit, but a page the person kept in Chromium at
	/// the listed site doesn't move silently when it fails: the app asks, as for any streaming site.
	@Test
	internal func aKeptPageWhoseVideoPlaysOnlyInWebKitIsPassedOnWhenItFails() async throws {
		let fixture = RouterFixture()
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let title = URL(string: "https://www.netflix.com/title/1")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: title))
		#expect(await fixture.router.move(news.id, to: .chromium, url: title))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == title }

		// Kept: the listed site's own pages don't move it back.
		fixture.chromium.show(news.id, title)
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)

		let asked = fixture.chromium.permitsClosingAsked.count
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: title))
		try await fixture.waitFor { forwarded.urls == [title] }
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.count == asked)
	}

	/// DEV-1188: a person who took Netflix off the list chose Chromium for it, so a failure doesn't
	/// move the page on its own: it goes to the app, which asks.
	@Test
	internal func anUnlistedSiteWhoseVideoPlaysOnlyInWebKitIsPassedOnWhenItFails() async throws {
		let fixture = RouterFixture()
		fixture.preferences.sites.removeAll { $0 == "netflix.com" }
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let title = URL(string: "https://www.netflix.com/title/1")!
		fixture.chromium.show(news.id, title, back: [news.reopeningURL])
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)

		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: title))
		try await fixture.waitFor { forwarded.urls == [title] }
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(!fixture.preferences.sites.contains("netflix.com"))
	}

	/// DEV-1188: a site the FairPlay helper keeps in Chromium plays there; its failures are the
	/// helper's to handle, and a site the person added is the app's to offer WebKit for.
	@Test
	internal func aSiteThatCanPlayInChromiumIsPassedOnWhenItFails() async throws {
		let fixture = RouterFixture()
		fixture.preferences = fixture.preferences.keepingInChromium(["https://open.spotify.com"])
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let player = URL(string: "https://open.spotify.com/album/1")!
		let other = URL(string: "https://video.example/watch/1")!

		fixture.chromium.show(news.id, player)
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))
		try await fixture.waitFor { forwarded.urls == [player] }
		fixture.chromium.show(news.id, other)
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: other))
		try await fixture.waitFor { forwarded.urls == [player, other] }
		#expect(fixture.router.engine(news.id) == .chromium)
	}

	/// DEV-1188: with WebKit pages off, Netflix stays in Chromium and the app explains why.
	@Test
	internal func withWebKitPagesOffAVideoOnlyInWebKitStaysAndIsReported() async throws {
		let fixture = RouterFixture()
		fixture.preferences.isEnabled = false
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let title = URL(string: "https://www.netflix.com/title/1")!

		fixture.chromium.show(news.id, title)
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: title))
		try await fixture.waitFor { forwarded.urls == [title] }
		#expect(fixture.router.engine(news.id) == .chromium)
	}

	@Test
	internal func aPageThatRefusesToLeaveIsAskedOncePerSite() async throws {
		let fixture = RouterFixture()
		fixture.chromium.permitsClosing = false
		let form = tab("https://form.example/")
		try await fixture.client.open(form)
		let player = URL(string: "https://open.spotify.com/")!

		fixture.chromium.show(form.id, player)
		try await fixture.waitFor { fixture.chromium.permitsClosingAsked.count == 1 }
		try await Task.sleep(for: .milliseconds(50))
		fixture.chromium.show(form.id, player.appending(path: "search"))
		try await Task.sleep(for: .milliseconds(100))

		#expect(fixture.router.engine(form.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked == [form.id])
	}

	@Test
	internal func aPendingAddressDoesntMoveThePageUntilItCommits() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/")!

		fixture.chromium.start(news.id, player, from: news.reopeningURL)
		try await Task.sleep(for: .milliseconds(100))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)

		fixture.chromium.show(news.id, player, back: [news.reopeningURL])
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.client.snapshot(news.id)?.navigation.canGoBack == true)
	}

	@Test
	internal func aHistoryTraversalMovesOnlyOnceTheListedPageHasLoaded() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/")!

		// Forward toward the player: its entry is current before it commits.
		fixture.chromium.traverse(news.id, to: player, back: [news.reopeningURL])
		try await Task.sleep(for: .milliseconds(100))
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)

		fixture.chromium.show(news.id, player, back: [news.reopeningURL])
		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
	}

	@Test
	internal func leavingTheKeptSiteForALocalFileEndsTheKeeping() async throws {
		let fixture = RouterFixture()
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/album/1")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == player }

		fixture.chromium.show(news.id, URL(filePath: "/tmp/notes.html"))
		fixture.chromium.show(news.id, player)

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
	}

	@Test
	internal func aKeptSiteWithATrailingDotStaysInChromium() async throws {
		let fixture = RouterFixture()
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com./album/1")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == player }

		fixture.chromium.show(news.id, player)
		try await Task.sleep(for: .milliseconds(100))

		#expect(fixture.router.engine(news.id) == .chromium)
	}

	@Test
	internal func leavingTheKeptSiteCountsWhileThePageStillLoads() async throws {
		let fixture = RouterFixture()
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/album/1")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == player }

		// An off-site page commits and redirects back before it finishes loading.
		fixture.chromium.traverse(news.id, to: URL(string: "https://redirect.example/")!, back: [])
		fixture.chromium.show(news.id, player)

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
	}

	/// DEV-1063: Back toward another site, stopped before it commits, leaves the page at the
	/// entry it kept in Chromium, and it stays there.
	@Test
	internal func aBackOffTheKeptSiteStoppedBeforeItCommitsKeepsThePage() async throws {
		let kept = try await keptPlayer()
		let news = URL(string: "https://news.example/")!

		kept.fixture.chromium.traverse(kept.tab.id, to: news, back: [], entryID: -1)
		kept.fixture.chromium.show(kept.tab.id, kept.player, back: [news])
		try await Task.sleep(for: .milliseconds(100))

		#expect(kept.fixture.router.engine(kept.tab.id) == .chromium)
	}

	/// DEV-1063: Back to another site that commits ends the keeping, so Forward to the listed
	/// site moves the page.
	@Test
	internal func aBackOffTheKeptSiteThatCommitsEndsTheKeeping() async throws {
		let kept = try await keptPlayer()
		let news = URL(string: "https://news.example/")!

		kept.fixture.chromium.traverse(kept.tab.id, to: news, back: [], entryID: -1)
		kept.fixture.chromium.show(kept.tab.id, news, entryID: -1)
		kept.fixture.chromium.show(kept.tab.id, kept.player, back: [news])

		try await kept.fixture.waitFor { kept.fixture.router.engine(kept.tab.id) == .webKit }
	}

	/// DEV-1063: a page that left the kept site while loading and comes back to it at another
	/// entry, as a redirect back does, has left it. Both come before the router hears either, and
	/// the events keep only the newest, as the engine's do: the entry changes show the departure.
	@Test
	internal func comingBackToTheKeptSiteAtAnotherEntryEndsTheKeeping() async throws {
		let kept = try await keptPlayer()
		let redirect = URL(string: "https://redirect.example/")!

		kept.fixture.chromium.traverse(kept.tab.id, to: redirect, back: [], entryID: 1)
		kept.fixture.chromium.show(kept.tab.id, kept.player, entryID: 2)

		try await kept.fixture.waitFor { kept.fixture.router.engine(kept.tab.id) == .webKit }
	}

	/// A tab at a listed site that was moved back to Chromium on purpose, and so kept there, its
	/// page at the player's entry 0 with news.example before it (DEV-1000).
	private func keptPlayer() async throws -> KeptPage {
		let fixture = RouterFixture()
		// Opened in WebKit, so Chromium has nothing before the page and the move opens it afresh.
		let news = tab("https://www.netflix.com/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/album/1")!
		#expect(await fixture.router.move(news.id, to: .webKit, url: player))
		#expect(await fixture.router.move(news.id, to: .chromium, url: player))
		try await fixture.waitFor { fixture.chromium.openedURLs.last == player }

		fixture.chromium.show(news.id, player, back: [URL(string: "https://news.example/")!])
		try await Task.sleep(for: .milliseconds(50))
		#expect(fixture.router.engine(news.id) == .chromium)
		return .init(fixture: fixture, tab: news, player: player)
	}

	@Test
	internal func aFailedReopeningStillStepsBack() async throws {
		let fixture = RouterFixture()
		let home = tab("https://www.spotify.com/")
		try await fixture.client.open(home)
		let player = URL(string: "https://open.spotify.com/track/1")!
		fixture.chromium.show(home.id, player, back: [URL(string: "https://www.spotify.com/")!])
		try await fixture.waitFor { fixture.router.engine(home.id) == .webKit }

		try await fixture.client.command(home.id, .back)
		try await fixture.waitFor { fixture.chromium.openedURLs.count == 2 }
		fixture.chromium.fail(home.id, player)

		try await fixture.waitFor { fixture.chromium.commands == [.navigate(URL(string: "https://www.spotify.com/")!)] }
	}

	@Test
	internal func aRequestForAPageThatMovedOnDoesNothing() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/")!
		fixture.chromium.commit(news.id, player)

		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))

		// The page leaves before the move starts.
		fixture.chromium.commit(news.id, URL(string: "https://elsewhere.example/")!)
		try await Task.sleep(for: .milliseconds(100))

		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)
		#expect(fixture.chromium.closed.isEmpty)
	}

	@Test
	internal func aFollowedMoveLoadsTheAddressThePageShowsWhenItStarts() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let first = URL(string: "https://open.spotify.com/track/A")!
		let second = URL(string: "https://open.spotify.com/track/B")!

		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: first))

		// The player moves on to another track before the move starts.
		fixture.chromium.commit(news.id, second)

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.cookieReads.map(\.url) == [second])
	}

	@Test
	internal func aPageThatReachedAnotherListedSiteFirstMovesThere() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/")!
		let netflix = URL(string: "https://www.netflix.com/browse")!

		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))
		fixture.chromium.commit(news.id, netflix)

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.cookieReads.map(\.url) == [netflix])
	}

	@Test
	internal func aMoveThatLostToAPendingNavigationDoesntFollowIt() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/")!
		let netflix = URL(string: "https://www.netflix.com/browse")!
		fixture.router.siteCookies = { [weak fixture] _, _, _ in

			// Another navigation starts while the cookies are read, and hasn't committed.
			fixture?.chromium.start(news.id, netflix, from: player)
			return []
		}

		fixture.chromium.show(news.id, player)
		try await fixture.waitFor { fixture.chromium.permitsClosingAsked.count == 1 }
		try await Task.sleep(for: .milliseconds(100))

		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked == [news.id])
		#expect(fixture.chromium.closed.isEmpty)
	}

	@Test
	internal func aPlayerThatChangesItsAddressWhileCookiesAreReadStillMoves() async throws {
		let fixture = RouterFixture()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let player = URL(string: "https://open.spotify.com/")!
		let home = URL(string: "https://open.spotify.com/intl-de")!
		fixture.router.siteCookies = { [weak fixture] _, _, _ in

			// The player rewrites its address before the first move goes ahead.
			if fixture?.chromium.navigations[news.id]?.url == player {
				fixture?.chromium.commit(news.id, home)
			}
			return []
		}

		fixture.chromium.show(news.id, player)

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(fixture.chromium.permitsClosingAsked == [news.id, news.id])
	}

	@Test
	internal func withWebKitPagesOffAListedSiteStaysInChromiumAndIsReported() async throws {
		let fixture = RouterFixture()
		fixture.preferences.isEnabled = false
		let news = tab("https://news.example/")
		try await fixture.client.open(news)
		let forwarded = fixture.forwardedRequests()
		let player = URL(string: "https://open.spotify.com/")!

		fixture.chromium.show(news.id, player)
		fixture.router.protectedMediaRequested(.init(tabID: news.id, profileID: profile, url: player))

		try await fixture.waitFor { forwarded.urls == [player] }
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)
	}

	// MARK: - Netflix opens in WebKit (DEV-1188)

	/// The preferences as the app gives them to the router: Settings' list, with the FairPlay
	/// helper's sites kept in Chromium (`ARX_FAIRPLAY_IN_CHROMIUM` on, FairPlay in the tab).
	private static func appPreferences(_ pages: WebKitPagePreferences = .init()) -> WebKitPagePreferences {
		pages.keepingInChromium(pages.bridgedOrigins(FairPlayInChromium.origins))
	}

	/// Netflix's pages: every one it shows is on `www.netflix.com` or `help.netflix.com`.
	nonisolated private static let netflixPages: [String] = [
		"https://netflix.com/",
		"https://www.netflix.com/",
		"https://www.netflix.com/pl-en/",
		"https://www.netflix.com/login",
		"https://www.netflix.com/browse",
		"https://www.netflix.com/title/80057281",
		"https://www.netflix.com/watch/80057281",
		"https://www.netflix.com/YourAccount",
		"https://help.netflix.com/en",
	]

	/// How a tab starts at a page. Typing in a new tab, a bookmark or saved tab, a restored tab,
	/// Peek and Little Arx all open the tab through the client, at its `reopeningURL`.
	nonisolated internal enum NewPage: CaseIterable, Sendable {
		case typedInANewTab
		case bookmark
		case restoredTab
	}

	@Test(arguments: NewPage.allCases, netflixPages)
	internal func netflixOpensInWebKitWithoutAPrompt(_ newPage: NewPage, _ address: String) async throws {
		let fixture = RouterFixture()
		fixture.preferences = Self.appPreferences()
		let forwarded = fixture.forwardedRequests()
		let url = URL(string: address)!
		var netflix: Tab
		switch newPage {
		case .typedInANewTab:
			netflix = tab(address)
		case .bookmark:
			netflix = tab("about:blank")
			netflix.savedDestination = .init(title: "Netflix", url: url)
		case .restoredTab:
			netflix = tab(address)
			netflix.restoration.title = "Netflix"
		}

		try await fixture.client.open(netflix)

		#expect(fixture.router.engine(netflix.id) == .webKit)
		#expect(fixture.client.snapshot(netflix.id)?.navigation.engine == .webKit)
		// Chromium never showed it, and nothing asked the app.
		#expect(fixture.chromium.opened.isEmpty)
		#expect(forwarded.urls.isEmpty)
	}

	/// An address typed in a Chromium tab moves it before Chromium loads it.
	@Test(arguments: netflixPages)
	internal func netflixTypedInAChromiumTabMovesBeforeChromiumLoadsIt(_ address: String) async throws {
		let fixture = RouterFixture()
		fixture.preferences = Self.appPreferences()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		try await fixture.client.command(news.id, .navigate(URL(string: address)!))

		#expect(fixture.router.engine(news.id) == .webKit)
		#expect(fixture.chromium.commands.isEmpty)
	}

	/// A link from another site, a redirect from one of Netflix's other domains (netflix.net, the
	/// country ones and http all land on https://www.netflix.com) or a script: the Chromium page
	/// moves as soon as it shows Netflix.
	@Test(arguments: [
		"https://www.netflix.com/title/80057281",
		"https://www.netflix.com/pl-en/",
		"https://help.netflix.com/en",
	])
	internal func aChromiumPageReachingNetflixMovesToWebKit(_ address: String) async throws {
		let fixture = RouterFixture()
		fixture.preferences = Self.appPreferences()
		let forwarded = fixture.forwardedRequests()
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		fixture.chromium.show(news.id, URL(string: address)!, back: [news.reopeningURL])

		try await fixture.waitFor { fixture.router.engine(news.id) == .webKit }
		#expect(forwarded.urls.isEmpty)
		// Back crosses to the page the link was on.
		#expect(fixture.client.snapshot(news.id)?.navigation.canGoBack == true)
	}

	/// Netflix's other domains and its http address aren't Netflix's pages: they redirect, and
	/// the page moves once it lands on www.netflix.com.
	@Test(arguments: ["https://netflix.net/", "https://www.netflix.ca/", "http://netflix.com/"])
	internal func netflixsOtherAddressesWaitForTheRedirect(_ address: String) async throws {
		let fixture = RouterFixture()
		fixture.preferences = Self.appPreferences()
		let alias = tab(address)
		try await fixture.client.open(alias)
		#expect(fixture.router.engine(alias.id) == .chromium)

		fixture.chromium.show(alias.id, URL(string: "https://www.netflix.com/pl-en/")!)

		try await fixture.waitFor { fixture.router.engine(alias.id) == .webKit }
	}

	/// Netflix stays a WebKit site whichever way protected media plays on the FairPlay helper's
	/// sites, and with the helper off: the helper keeps only Spotify's player in Chromium.
	@Test(arguments: [ProtectedMediaPlayback.fairPlayInTab, .webKitPage], [true, false])
	internal func netflixOpensInWebKitWhateverTheFairPlayHelperDoes(_ playback: ProtectedMediaPlayback, _ helperIsOn: Bool) async throws {
		let fixture = RouterFixture()
		var pages = WebKitPagePreferences()
		pages.protectedMedia = playback
		fixture.preferences = helperIsOn ? Self.appPreferences(pages) : pages
		let netflix = tab("https://www.netflix.com/browse")
		let spotify = tab("https://open.spotify.com/track/1")

		try await fixture.client.open(netflix)
		try await fixture.client.open(spotify)

		#expect(fixture.router.engine(netflix.id) == .webKit)
		let spotifyStays = helperIsOn && playback == .fairPlayInTab
		#expect(fixture.router.engine(spotify.id) == (spotifyStays ? .chromium : .webKit))
	}

	/// The person's way back: Netflix taken off the list, in the site menu or Settings, opens in
	/// Chromium from every entry point, and stays there across a save.
	@Test
	internal func netflixTakenOffTheListStaysInChromium() async throws {
		let fixture = RouterFixture()
		var pages = WebKitPagePreferences()
		let didRemove = pages.remove(URL(string: "https://www.netflix.com/browse")!)
		#expect(didRemove)
		pages = try JSONDecoder().decode(WebKitPagePreferences.self, from: JSONEncoder().encode(pages))
		fixture.preferences = Self.appPreferences(pages)
		let netflix = tab("https://www.netflix.com/browse")
		let news = tab("https://news.example/")

		try await fixture.client.open(netflix)
		try await fixture.client.open(news)
		try await fixture.client.command(news.id, .navigate(URL(string: "https://www.netflix.com/title/1")!))
		fixture.chromium.show(news.id, URL(string: "https://www.netflix.com/title/1")!, back: [news.reopeningURL])
		try await Task.sleep(for: .milliseconds(100))

		#expect(fixture.router.engine(netflix.id) == .chromium)
		#expect(fixture.router.engine(news.id) == .chromium)
		#expect(fixture.chromium.permitsClosingAsked.isEmpty)
	}

	// MARK: - Scripts (DEV-1356)

	/// A WebKit tab showing `text` at the listed address, with no network: the page's own
	/// document stands in for the site.
	private func webKitPage(
		_ fixture: RouterFixture,
		profile: Profile.ID? = nil,
		text: String = "Hallo Welt"
	) async throws -> Tab {
		let netflix = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile ?? self.profile,
			restoration: .init(title: "", url: URL(string: "https://www.netflix.com/browse")!)
		)
		try await fixture.client.open(netflix)
		let page = try #require(fixture.router.pages.page(netflix.id))
		page.webView.loadHTMLString(
			"<html lang=de><title>Netflix</title><p>\(text)</p></html>",
			baseURL: URL(string: "https://www.netflix.com/browse")!
		)
		try await fixture.waitFor {
			!page.webView.isLoading && page.webView.url?.host() == "www.netflix.com" && page.webView.title == "Netflix"
		}
		return netflix
	}

	@Test
	internal func translationScriptsRunInTheWebKitPage() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		let text = try await fixture.client.evaluateTranslationScript(
			netflix.id,
			"return document.querySelector('p').textContent",
			1024,
			5000
		)
		#expect(text == .value("\"Hallo Welt\""))
		#expect(fixture.chromium.translationScripts.isEmpty)

		// A Chromium tab's scripts stay Chromium's.
		#expect(try await fixture.client.evaluateTranslationScript(news.id, "return 1", 1024, 5000) == .value("\"chromium\""))
		#expect(fixture.chromium.translationScripts == [news.id])
	}

	/// The developer world takes agents' and AppleScript's scripts, and only Chromium's hides
	/// cookies and passwords from them.
	@Test
	internal func developerScriptsNeverReachAWebKitPage() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let news = tab("https://news.example/")
		try await fixture.client.open(news)

		await #expect(throws: BrowserDeveloperFailure.unavailable) {
			try await fixture.client.evaluateScript(netflix.id, "return document.cookie", 1024, 5000, { true })
		}
		#expect(fixture.chromium.scripts.isEmpty)
		#expect(try await fixture.client.evaluateScript(news.id, "return 1", 1024, 5000, { true }) == .value("\"chromium\""))
		#expect(fixture.chromium.scripts == [news.id])
	}

	@Test
	internal func privateWebKitPagesTranslate() async throws {
		let fixture = RouterFixture()
		let privateProfile = Profile.ID(rawValue: UUID())
		try fixture.client.preparePrivateProfile(privateProfile, profile)
		let page = try await webKitPage(fixture, profile: privateProfile)
		#expect(fixture.router.pages.page(page.id)?.isPrivate == true)

		#expect(try await fixture.client.evaluateTranslationScript(page.id, "return document.title", 1024, 5000) == .value("\"Netflix\""))
		#expect(fixture.chromium.translationScripts.isEmpty)
	}

	@Test
	internal func aClosedWebKitPagesScriptsAreStale() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let script = Task { @MainActor in
			try await fixture.client.evaluateTranslationScript(netflix.id, "await new Promise(() => {})", 1024, 5000)
		}
		try await Task.sleep(for: .milliseconds(50))
		fixture.client.close(netflix.id)

		await #expect(throws: BrowserDeveloperFailure.self) { try await script.value }
	}

	// MARK: - Zoom (DEV-1360)

	private static let netflixHost: String = "www.netflix.com"

	@Test
	internal func zoomStepsAreRememberedForTheSite() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let page = try #require(fixture.router.pages.page(netflix.id))
		try await fixture.waitFor { fixture.chromium.siteSettingsReads.contains(profile) }

		try await fixture.client.command(netflix.id, .zoom(.zoomIn))
		#expect(page.zoom == 1.1)
		#expect(fixture.client.pageZoom(netflix.id) == 1.1)
		try await fixture.client.command(netflix.id, .zoom(.zoomIn))
		#expect(page.zoom == 1.25)
		#expect(fixture.chromium.siteSettings[profile]?.zoom(for: Self.netflixHost) == 1.25)

		// Actual Size takes the site's own level away.
		try await fixture.client.command(netflix.id, .zoom(.actualSize))
		#expect(page.zoom == 1)
		#expect(fixture.chromium.siteEdits.map(\.edit) == [
			.setZoom(host: Self.netflixHost, factor: 1.1),
			.setZoom(host: Self.netflixHost, factor: 1.25),
			.setZoom(host: Self.netflixHost, factor: nil),
		])
		#expect(fixture.chromium.siteEdits.allSatisfy { $0.profile == profile })
		#expect(fixture.chromium.siteSettings[profile]?.zoom(for: Self.netflixHost) == nil)
		#expect(fixture.chromium.commands.isEmpty)
	}

	@Test
	internal func aWebKitPageOpensAtItsSitesZoom() async throws {
		let fixture = RouterFixture()
		fixture.chromium.siteSettings[profile] = .init(zoom: [.init(host: Self.netflixHost, factor: 1.5)])
		let netflix = try await webKitPage(fixture)
		let page = try #require(fixture.router.pages.page(netflix.id))
		try await fixture.waitFor { page.zoom == 1.5 }

		// The next document at the site commits at the same level.
		page.webView.loadHTMLString("<title>Netflix</title><p>Again</p>", baseURL: URL(string: "https://www.netflix.com/title/1")!)
		try await fixture.waitFor { !page.webView.isLoading && page.webView.url?.path() == "/title/1" }
		#expect(page.zoom == 1.5)
	}

	@Test
	internal func theProfilesDefaultZoomAppliesAndStepsInclude() async throws {
		let fixture = RouterFixture()
		fixture.chromium.siteSettings[profile] = .init(defaultZoom: 1.2)
		let netflix = try await webKitPage(fixture)
		let page = try #require(fixture.router.pages.page(netflix.id))
		try await fixture.waitFor { page.zoom == 1.2 }

		// Chrome's steps take the default in among its levels, as a Chromium tab's do.
		try await fixture.client.command(netflix.id, .zoom(.zoomIn))
		#expect(page.zoom == 1.25)
		try await fixture.client.command(netflix.id, .zoom(.zoomOut))
		#expect(page.zoom == 1.2)

		// Back at the default the site has no level of its own, as Chromium stores it.
		#expect(fixture.chromium.siteEdits.last?.edit == .setZoom(host: Self.netflixHost, factor: nil))
		try await fixture.client.command(netflix.id, .zoom(.actualSize))
		#expect(page.zoom == 1.2)
	}

	@Test
	internal func siteSettingsChangesReachOpenPages() async throws {
		let fixture = RouterFixture()
		let netflix = try await webKitPage(fixture)
		let page = try #require(fixture.router.pages.page(netflix.id))
		try await fixture.waitFor { fixture.chromium.siteSettingsReads.contains(profile) }

		// Settings or a Chromium tab of the site changed it.
		fixture.chromium.changeElsewhere(profile) { $0.zoom = [.init(host: Self.netflixHost, factor: 2)] }
		try await fixture.waitFor { page.zoom == 2 }

		// The site menu's Reset Zoom, through the router's client: at once, without a change event.
		_ = try await fixture.client.changeSiteSettings(profile, .setZoom(host: Self.netflixHost, factor: nil))
		#expect(page.zoom == 1)

		// Another profile's change leaves the page alone; its own default zoom reaches it.
		fixture.chromium.changeElsewhere(Profile.ID(rawValue: UUID())) { $0.defaultZoom = 3 }
		fixture.chromium.changeElsewhere(profile) { $0.defaultZoom = 0.9 }
		try await fixture.waitFor { page.zoom == 0.9 }
	}

	@Test
	internal func privatePagesKeepTheirZoomInTheWindow() async throws {
		let fixture = RouterFixture()
		fixture.chromium.siteSettings[profile] = .init(zoom: [.init(host: Self.netflixHost, factor: 1.5)])
		let privateProfile = Profile.ID(rawValue: UUID())
		try fixture.client.preparePrivateProfile(privateProfile, profile)
		let first = try await webKitPage(fixture, profile: privateProfile)
		let firstPage = try #require(fixture.router.pages.page(first.id))

		// From the profile that opened the window.
		try await fixture.waitFor { firstPage.zoom == 1.5 }
		try await fixture.client.command(first.id, .zoom(.zoomIn))
		#expect(firstPage.zoom == 1.75)

		// The window's other pages of the site follow it; the profile's site settings don't.
		let second = try await webKitPage(fixture, profile: privateProfile)
		let secondPage = try #require(fixture.router.pages.page(second.id))
		try await fixture.waitFor { secondPage.zoom == 1.75 }
		#expect(fixture.chromium.siteEdits.isEmpty)
		#expect(fixture.chromium.siteSettings[profile]?.zoom(for: Self.netflixHost) == 1.5)

		try await fixture.client.command(second.id, .zoom(.actualSize))
		try await fixture.waitFor { firstPage.zoom == 1 && secondPage.zoom == 1 }
		#expect(fixture.chromium.siteEdits.isEmpty)
	}

	@Test
	internal func storeIdentifiersAreStableAndPerProfile() async throws {
		let first = WebKitPages.dataStoreIdentifier(for: profile)
		#expect(first == WebKitPages.dataStoreIdentifier(for: profile))
		#expect(first != WebKitPages.dataStoreIdentifier(for: .init(rawValue: UUID())))
		#expect(first != profile.rawValue)
	}

	@Test
	internal func downloadsGetAFreeName() async throws {
		let folder = URL(filePath: "/tmp/downloads")
		let taken: Set<String> = ["/tmp/downloads/song.mp3", "/tmp/downloads/song 2.mp3"]
		let destination = WebKitDownloads.freeDestination(for: "song.mp3", in: folder) { taken.contains($0.path) }
		#expect(destination.lastPathComponent == "song 3.mp3")
		#expect(WebKitDownloads.freeDestination(for: "a/b:c", in: folder) { _ in false }.lastPathComponent == "a-b-c")
	}
}

/// A tab kept in Chromium at a listed site, from `PageEngineRouterTests.keptPlayer()`.
@MainActor
private struct KeptPage {
	internal let fixture: RouterFixture
	internal let tab: Tab
	internal let player: URL
}

@MainActor
internal final class RouterFixture {
	internal let chromium: FakeChromium = .init()
	internal let router: PageEngineRouter
	internal var preferences: WebKitPagePreferences = .init()
	internal var cookieReads: [(profile: Profile.ID, tab: Tab.ID?, url: URL)] = []
	internal var changes: [PageEngineChange] = []
	private var changeTask: Task<Void, Never>?

	deinit { changeTask?.cancel() }

	internal init() {
		router = .init(chromium: chromium.client, chromiumSurface: chromium.surface, pages: .init(stores: .inMemory))
		router.preferences = { [weak self] in self?.preferences ?? .init() }
		router.siteCookies = { [weak self] profile, tab, url in
			self?.cookieReads.append((profile, tab, url))
			return []
		}
		let stream = router.pageEngines.changes()
		changeTask = Task { [weak self] in
			for await change in stream { self?.changes.append(change) }
		}
	}

	internal var client: BrowserEngineClient { router.client }

	/// Records the protected media requests the router passes on to the app.
	internal func forwardedRequests() -> RequestRecorder {
		let recorder = RequestRecorder()
		let requests = router.pageEngines.protectedMediaRequests()
		recorder.task = Task { [weak recorder] in
			for await request in requests { recorder?.urls.append(request.url) }
		}
		return recorder
	}

	internal func waitFor(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 200 where !condition() {
			try await Task.sleep(for: .milliseconds(10))
		}
		#expect(condition())
	}
}

@MainActor
internal final class RequestRecorder {
	internal var urls: [URL] = []
	internal var task: Task<Void, Never>?

	deinit { task?.cancel() }
}

@MainActor
internal final class FakeChromium {
	internal var opened: [Tab.ID] = []
	internal var openedURLs: [URL] = []
	internal var commands: [BrowserEngineClient.Command] = []
	internal var closed: [Tab.ID] = []
	internal var permitsClosingAsked: [Tab.ID] = []
	internal var permitsClosing: Bool = true

	/// How long a page takes to answer beforeunload. A question asked while it answers hears
	/// the same answer, as `ChromiumRuntime.permitsClosing` gives it (DEV-1188).
	internal var closingAnswerDelay: Duration?
	private var closingAnswers: [Tab.ID: Task<Bool, Never>] = [:]
	internal var detachedHosts: [NSView] = []

	/// The tabs whose developer-world and translation-world scripts reached Chromium (DEV-1356).
	internal var scripts: [Tab.ID] = []
	internal var translationScripts: [Tab.ID] = []
	internal var readerScripts: [Tab.ID] = []

	/// Cookies the engine switch copied back into a profile's Chromium store.
	internal var importedCookies: [(profile: Profile.ID, cookies: [BrowserImportedCookie])] = []
	internal var darkPages: [DarkPagesConfiguration] = []

	/// What the router last told each page's own swipe about the WebKit pages beside it.
	internal var sharedHistory: [Tab.ID: (back: Bool, forward: Bool)] = [:]

	/// Each profile's site settings (DEV-1360), the edits written to them, and the profiles read.
	internal var siteSettings: [Profile.ID: SiteSettings] = [:]
	internal var siteEdits: [(profile: Profile.ID, edit: SiteSettingsEdit)] = []
	internal var siteSettingsReads: [Profile.ID] = []
	private var privateProfiles: Set<Profile.ID> = []
	private var siteSettingsObservers: [AsyncStream<Profile.ID>.Continuation] = []

	/// Settings or a Chromium tab changed the profile's site settings.
	internal func changeElsewhere(
		_ profile: Profile.ID,
		_ change: (inout SiteSettings) -> Void
	) {
		change(&siteSettings[profile, default: .init()])
		for observer in siteSettingsObservers { observer.yield(profile) }
	}

	/// What each page shows when a test set it; otherwise the last opened address.
	internal var navigations: [Tab.ID: BrowserNavigation] = [:]
	private var sessions: Set<Tab.ID> = []

	/// `events` subscribers, which keep only the newest navigation, as the engine's do.
	private var observers: [Tab.ID: [AsyncStream<BrowserNavigation>.Continuation]] = [:]

	/// `entryChanges` subscribers, and the current entry each page last showed them.
	private var entryObservers: [Tab.ID: [AsyncStream<BrowserNavigation>.Continuation]] = [:]
	private var shownEntries: [Tab.ID: (entry: BrowserNavigation.Entry, isLoading: Bool)] = [:]

	/// The page commits `url`, with `back` before it in its history, and reports it. The entries
	/// in `back` are numbered up to `entryID`, `url`'s.
	internal func show(
		_ id: Tab.ID,
		_ url: URL,
		back: [URL] = [],
		entryID: Int = 0,
		forward: [URL] = []
	) {
		var history = back.enumerated().map { offset, url in
			BrowserNavigation.Entry(id: entryID + offset - back.count, url: url, title: "", isCurrent: false)
		}
		history.append(.init(id: entryID, url: url, title: "", isCurrent: true))
		history += forward.enumerated().map { offset, url in
			BrowserNavigation.Entry(id: entryID + offset + 1, url: url, title: "", isCurrent: false)
		}
		let navigation = BrowserNavigation(
			url: url,
			canGoBack: !back.isEmpty,
			canGoForward: !forward.isEmpty,
			history: history
		)
		navigations[id] = navigation
		report(navigation, for: id)
	}

	/// The page commits `url` without reporting it, as a page that changes its address between
	/// the events the router hears.
	internal func commit(
		_ id: Tab.ID,
		_ url: URL
	) {
		navigations[id] = .init(url: url, history: [.init(id: 0, url: url, title: "", isCurrent: true)])
	}

	/// A new page opening at `url`, before it has any history entry.
	internal func opening(
		_ id: Tab.ID,
		_ url: URL
	) {
		let navigation = BrowserNavigation(url: url, isLoading: true, history: [])
		navigations[id] = navigation
		report(navigation, for: id)
	}

	/// The page failed to load `url`, with no history.
	internal func fail(
		_ id: Tab.ID,
		_ url: URL
	) {
		let navigation = BrowserNavigation(url: url, errorCode: -106)
		navigations[id] = navigation
		report(navigation, for: id)
	}

	/// A history traversal toward `url`, reported before it commits: its entry is already the
	/// current one, and the page is loading. The entries are numbered as `show` numbers them.
	internal func traverse(
		_ id: Tab.ID,
		to url: URL,
		back: [URL],
		entryID: Int = 0
	) {
		var history = back.enumerated().map { offset, url in
			BrowserNavigation.Entry(id: entryID + offset - back.count, url: url, title: "", isCurrent: false)
		}
		history.append(.init(id: entryID, url: url, title: "", isCurrent: true))
		let navigation = BrowserNavigation(url: url, isLoading: true, canGoBack: true, history: history)
		navigations[id] = navigation
		report(navigation, for: id)
	}

	/// A navigation the browser started for `url`, reported before it commits: the address is
	/// `url`, while the current history entry is still `from`.
	internal func start(
		_ id: Tab.ID,
		_ url: URL,
		from: URL
	) {
		let navigation = BrowserNavigation(
			url: url,
			isLoading: true,
			history: [.init(id: 0, url: from, title: "", isCurrent: true)]
		)
		navigations[id] = navigation
		report(navigation, for: id)
	}

	internal var client: BrowserEngineClient {
		var client = BrowserEngineClient(
			status: { .ready },
			snapshot: { [weak self] id in
				guard let self, self.sessions.contains(id) else { return nil }
				return .init(navigation: self.navigations[id] ?? .init(url: self.openedURLs.last), revision: 1)
			},
			openAuthorized: { [weak self] tab, _ in
				self?.opened.append(tab.id)
				self?.openedURLs.append(tab.reopeningURL)
				self?.sessions.insert(tab.id)
			},
			closeAuthorized: { _, _, _, didClose in
				didClose()
				return true
			},
			open: { [weak self] tab in
				self?.opened.append(tab.id)
				self?.openedURLs.append(tab.reopeningURL)
				self?.sessions.insert(tab.id)
			},
			command: { [weak self] _, command in self?.commands.append(command) },
			permitsClosing: { [weak self] id in
				guard let self else { return true }
				self.permitsClosingAsked.append(id)
				guard let delay = self.closingAnswerDelay else { return self.permitsClosing }
				if let answer = self.closingAnswers[id] { return await answer.value }
				let answer = Task { [weak self] in
					try? await Task.sleep(for: delay)
					self?.closingAnswers[id] = nil
					return self?.permitsClosing ?? true
				}
				self.closingAnswers[id] = answer
				return await answer.value
			},
			close: { [weak self] id in
				self?.closed.append(id)
				self?.sessions.remove(id)
				self?.navigations[id] = nil
				self?.observers.removeValue(forKey: id)?.forEach { $0.finish() }
				self?.entryObservers.removeValue(forKey: id)?.forEach { $0.finish() }
				self?.shownEntries[id] = nil
			},
			events: { [weak self] id in
				let (stream, continuation) = AsyncStream<BrowserNavigation>.makeStream(bufferingPolicy: .bufferingNewest(1))
				self?.observers[id, default: []].append(continuation)
				return stream
			}
		)
		client.setSharedHistory = { [weak self] id, back, forward in
			self?.sharedHistory[id] = (back, forward)
		}
		client.preparePrivateProfile = { [weak self] profile, _ in self?.privateProfiles.insert(profile) }
		client.siteSettingsAreAvailable = { true }

		// A private profile has no site settings, as Chromium's.
		client.siteSettings = { [weak self] profile throws(SiteSettingsFailure) in
			guard let self, !self.privateProfiles.contains(profile) else { throw .unavailable }
			self.siteSettingsReads.append(profile)
			return self.siteSettings[profile] ?? .init()
		}
		client.changeSiteSettings = { [weak self] profile, edit throws(SiteSettingsFailure) in
			guard let self, !self.privateProfiles.contains(profile) else { throw .unavailable }
			self.siteEdits.append((profile, edit))
			var settings = self.siteSettings[profile] ?? .init()
			if case let .setZoom(host, factor) = edit {
				if let host {
					var levels = settings.zoom.filter { $0.host != host }
					if let factor, !SiteSettings.sameZoom(factor, settings.defaultZoom) {
						levels.append(.init(host: host, factor: factor))
					}
					settings.zoom = levels
				} else if let factor {
					settings.defaultZoom = factor
				}
			}
			self.siteSettings[profile] = settings
			return settings
		}
		client.siteSettingsChanges = { [weak self] in
			let (stream, continuation) = AsyncStream<Profile.ID>.makeStream()
			self?.siteSettingsObservers.append(continuation)
			return stream
		}
		client.evaluateScript = { [weak self] id, _, _, _, _ in
			self?.scripts.append(id)
			return .value("\"chromium\"")
		}
		client.evaluateTranslationScript = { [weak self] id, _, _, _ in
			self?.translationScripts.append(id)
			return .value("\"chromium\"")
		}
		client.importCookies = { [weak self] profile, cookies throws(BrowserCredentialImportFailure) in
			self?.importedCookies.append((profile, cookies))
			return .init(accepted: [])
		}
		client.evaluateReaderScript = { [weak self] id, _, _, _ in
			self?.readerScripts.append(id)
			return .value("\"chromium\"")
		}
		client.setDarkPages = { [weak self] in self?.darkPages.append($0) }
		client.entryChanges = { [weak self] id in
			let (stream, continuation) = AsyncStream<BrowserNavigation>.makeStream()
			self?.entryObservers[id, default: []].append(continuation)
			if let navigation = self?.navigations[id] { continuation.yield(navigation) }
			return stream
		}
		return client
	}

	/// Reports the page's navigation to its events, and to its entry changes when its current
	/// history entry changed or started or finished loading, as the engine does.
	private func report(
		_ navigation: BrowserNavigation,
		for id: Tab.ID
	) {
		for observer in observers[id, default: []] { observer.yield(navigation) }
		guard
			let entry = navigation.history.first(where: \.isCurrent),
			shownEntries[id].map({
				$0.entry.id == entry.id && $0.entry.url == entry.url && $0.isLoading == navigation.isLoading
			}) != true
		else { return }

		shownEntries[id] = (entry, navigation.isLoading)
		for observer in entryObservers[id, default: []] { observer.yield(navigation) }
	}

	internal var surface: BrowserSurfaceClient {
		.init(
			attach: { _, _ in },
			detach: { [weak self] host in self?.detachedHosts.append(host) }
		)
	}
}
