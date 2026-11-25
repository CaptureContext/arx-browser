import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// DEV-1278: a WebKit page's swipe list asks its profile's site icons for each entry, and a
/// private page never asks.
@Suite(.serialized)
@MainActor
internal struct WebKitPageSiteIconTests {
	private let profile: Profile.ID = .init(rawValue: UUID())

	private func tab() -> Tab {
		.init(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "One", url: URL(string: "https://one.example")!)
		)
	}

	private func document(_ name: String) -> URL {
		URL(string: "data:text/html,<title>\(name)</title><p>\(name)")!
	}

	private func waitFor(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 300 where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	/// Every key the pages asked for.
	@MainActor
	private final class Asked {
		var keys: [(Profile.ID, URL, Bool)] = []
	}

	private func pages(_ asked: Asked) -> WebKitPages {
		let pages = WebKitPages(stores: .inMemory)
		pages.siteIcons = { profile, url, mayFetch in
			asked.keys.append((profile, url, mayFetch))
			return AsyncStream { $0.yield(WebKitHistorySwipeTests.png()) }
		}
		return pages
	}

	@Test
	internal func theSwipeListAsksTheProfilesIconForEachEntry() async throws {
		let asked = Asked()
		let pages = pages(asked)
		let page = pages.make(tab(), isPrivate: false)
		page.load(document("one"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("one") && !page.webView.isLoading }
		page.load(document("two"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("two") && !page.webView.isLoading }

		let entries = page.swipeEntries(.back)
		#expect(entries.map(\.url) == [document("one")])

		let swipe = try #require(page.historySwipe)
		var icons: [Data?] = []
		for await png in swipe.icons(document("one"), true) {
			icons.append(png)
			break
		}
		#expect(icons == [WebKitHistorySwipeTests.png()])
		#expect(asked.keys.map(\.0) == [profile])
		#expect(asked.keys.map(\.1) == [document("one")])
		#expect(asked.keys.map(\.2) == [true])
		withExtendedLifetime(pages) {}
	}

	@Test
	internal func theChromiumPagesInTheListCarryTheirAddresses() {
		let pages = pages(Asked())
		let page = pages.make(tab(), isPrivate: false)
		page.sharedBehind = [
			.init(url: URL(string: "https://search.example/?q=film")!, title: "Search"),
			.init(url: URL(string: "https://search.example/")!, title: ""),
		]
		page.sharedAhead = [.init(url: URL(string: "https://typed.example/")!, title: "Typed")]

		#expect(page.swipeEntries(.back).map(\.url) == [
			URL(string: "https://search.example/?q=film"),
			URL(string: "https://search.example/"),
		])
		// An entry without a title shows its host.
		#expect(page.swipeEntries(.back).map(\.title) == ["Search", "search.example"])
		#expect(page.swipeEntries(.forward).map(\.url) == [URL(string: "https://typed.example/")])
	}

	/// A private page neither reads nor fills its profile's icons: its rows keep the globe.
	@Test
	internal func aPrivatePageNeverAsks() async throws {
		let asked = Asked()
		let pages = pages(asked)
		let page = pages.make(tab(), isPrivate: true)
		#expect(page.siteIcons == nil)

		let swipe = try #require(page.historySwipe)
		var icons: [Data?] = []
		for await png in swipe.icons(document("one"), true) { icons.append(png) }
		#expect(icons.isEmpty)
		#expect(asked.keys.isEmpty)
		withExtendedLifetime(pages) {}
	}
}
