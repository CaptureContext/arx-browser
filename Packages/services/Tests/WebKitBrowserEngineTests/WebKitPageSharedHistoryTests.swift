import BrowserCore
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// A WebKit page's side of the history it shares with the rest of the tab's (DEV-1293).
@Suite(.serialized)
@MainActor
internal struct WebKitPageSharedHistoryTests {
	private func page() -> WebKitPage {
		.init(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: true,
			dataStore: .nonPersistent(),
			swipes: true
		)
	}

	private func document(_ name: String) -> URL {
		URL(string: "data:text/html,<title>\(name)</title><p>\(name)")!
	}

	private func foreign(_ host: String) -> SharedHistory.Foreign {
		.init(url: URL(string: "https://\(host)/")!, title: host)
	}

	private func waitFor(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 300 where !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(condition())
	}

	@Test
	internal func theHistoryAheadTakesThePlaceOfTheEntriesAfterTheOneShown() async throws {
		let page = page()
		page.load(document("one"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("one") && !page.webView.isLoading }
		page.load(document("two"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("two") && !page.webView.isLoading }
		page.goBack()
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("one") && !page.webView.isLoading }
		#expect(page.navigation.canGoForward)

		// The tab left "one" for a typed address in Chromium, went on from there, and came back.
		var reached: [Int] = []
		page.onShared = { reached.append($0) }
		page.sharedAhead = [foreign("typed.example"), foreign("story.example")]

		// "two" is no longer ahead; both Chromium pages are, nearest first.
		#expect(page.forwardItems.isEmpty)
		#expect(page.navigation.canGoForward)
		#expect(page.navigation.history.map(\.id) == [0, SharedHistory.aheadID, SharedHistory.aheadID + 1])
		#expect(page.navigation.history.map(\.url.host) == [nil, "typed.example", "story.example"])
		#expect(page.swipeEntries(.forward).map(\.navigation) == [
			.shared(SharedHistory.aheadID),
			.shared(SharedHistory.aheadID + 1),
		])

		page.goForward()
		page.goToEntry(SharedHistory.aheadID + 1)
		// One that isn't listed goes nowhere.
		page.goToEntry(SharedHistory.aheadID + 2)
		#expect(reached == [SharedHistory.aheadID, SharedHistory.aheadID + 1])
		#expect(page.webView.backForwardList.currentItem?.url == document("one"))
	}

	@Test
	internal func aNewPageFromTheEntryShownDropsTheHistoryAhead() async throws {
		let page = page()
		page.load(document("one"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("one") && !page.webView.isLoading }
		var cut = 0
		page.onSharedAheadCut = { cut += 1 }
		page.sharedAhead = [foreign("typed.example"), foreign("story.example")]
		#expect(page.navigation.canGoForward)

		page.load(document("three"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("three") && !page.webView.isLoading }

		#expect(page.sharedAhead.isEmpty)
		#expect(cut == 1)
		#expect(!page.navigation.canGoForward)
		#expect(page.navigation.history.allSatisfy { SharedHistory.aheadIndex($0.id) == nil })
	}

	@Test
	internal func everyEntryBehindIsInTheHistoryListAndTheSwipe() async throws {
		let page = page()
		page.sharedBehind = [foreign("story.example"), foreign("w1.example"), foreign("news.example")]
		var reached: [Int] = []
		page.onShared = { reached.append($0) }
		page.load(document("one"))
		try await waitFor { page.webView.backForwardList.currentItem?.url == document("one") && !page.webView.isLoading }

		// In order, oldest first in the list, and nearest first in the swipe.
		#expect(page.navigation.history.map(\.id) == [
			SharedHistory.behindID - 2,
			SharedHistory.behindID - 1,
			SharedHistory.behindID,
			0,
		])
		#expect(page.navigation.history.first?.url.host == "news.example")
		#expect(page.swipeEntries(.back).map(\.url?.host) == ["story.example", "w1.example", "news.example"])
		#expect(page.navigation.canGoBack)

		page.goBack()
		page.goToEntry(SharedHistory.behindID - 2)
		#expect(reached == [SharedHistory.behindID, SharedHistory.behindID - 2])
	}
}
