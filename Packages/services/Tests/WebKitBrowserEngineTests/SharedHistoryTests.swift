import BrowserCore
import Foundation
import Testing

@testable import WebKitBrowserEngine

/// One tab's whole history across its two engines (DEV-1293), as the router keeps it.
internal struct SharedHistoryTests {
	private func url(_ host: String) -> URL {
		URL(string: "https://\(host)/")!
	}

	/// A Chromium page's navigation showing `hosts[current]`, with ids from `firstID`.
	private func chromium(
		_ hosts: [String],
		current: Int,
		firstID: Int = 1,
		isLoading: Bool = false
	) -> BrowserNavigation {
		.init(
			url: url(hosts[current]),
			isLoading: isLoading,
			history: hosts.enumerated().map { index, host in
				.init(id: firstID + index, url: url(host), title: host, isCurrent: index == current)
			}
		)
	}

	/// The hosts of the timeline's entries, a WebKit run's as `W<run>:<host>`.
	private func hosts(_ timeline: SharedHistory.Timeline) -> [String] {
		timeline.items.map { item in
			let host = item.url.host() ?? ""
			return item.place.run.map { "W\($0):\(host)" } ?? host
		}
	}

	/// a, b, c in Chromium, then a WebKit page from c: what Max saw on Spotify.
	private func chromiumThenWebKit() -> SharedHistory.Timeline {
		var timeline = SharedHistory.Timeline(chromium: chromium(["a", "b", "c"], current: 2))
		timeline.reopening = (2, url("c"), 3)
		timeline.cut(after: 2)
		timeline.insertRun(at: 3, url: url("spotify"))
		timeline.webKitReported(run: 0, entries: [.init(id: 0, url: url("spotify"), title: "spotify", isCurrent: true)])
		return timeline
	}

	@Test
	internal func aWebKitPageListsEveryChromiumPageBeforeIt() {
		let timeline = chromiumThenWebKit()

		#expect(hosts(timeline) == ["a", "b", "c", "W0:spotify"])
		#expect(timeline.foreignBehind.map(\.item.url.host) == ["c", "b", "a"])
		#expect(timeline.foreignAhead.isEmpty)
		// The history list's third entry back is the first Chromium page.
		#expect(timeline.position(ofShared: SharedHistory.behindID - 2) == 0)
		#expect(timeline.position(ofShared: SharedHistory.behindID - 3) == nil)
	}

	@Test
	internal func aChromiumPageListsEveryWebKitEntryAndThePagesAroundThem() {
		var timeline = chromiumThenWebKit()
		timeline.webKitReported(run: 0, entries: [
			.init(id: -1, url: url("spotify"), title: "spotify", isCurrent: false),
			.init(id: 0, url: url("album"), title: "album", isCurrent: true),
		])

		// Back to b: Chromium reopens with its saved history and shows b.
		timeline.sessions[0] = .init(state: nil, entries: [], current: 1)
		timeline.current = 1
		timeline.liveRun = nil
		timeline.chromiumIDs = []
		#expect(timeline.chromiumReported(chromium(["a", "b", "c"], current: 1, firstID: 7)) == .followed)

		let joined = timeline.joined(chromium(["a", "b", "c"], current: 1, firstID: 7))
		#expect(joined?.history.map(\.id) == [7, 8, 9, SharedHistory.aheadID, SharedHistory.aheadID + 1])
		#expect(joined?.history.map(\.url.host) == ["a", "b", "c", "spotify", "album"])
		#expect(joined?.canGoForward == true)
		#expect(timeline.position(ofShared: SharedHistory.aheadID + 1) == 4)
	}

	@Test
	internal func aTypedAddressComesAfterTheWebKitPageAndKeepsTheChromiumPagesBeforeIt() {
		var timeline = chromiumThenWebKit()

		// "x", typed in WebKit: Chromium reopens at c and navigates there.
		timeline.cut(after: timeline.current)
		timeline.appendAwaited(url("x"))
		timeline.chromiumIDs = []
		_ = timeline.chromiumReported(chromium(["a", "b", "c"], current: 2), holding: 2)
		#expect(timeline.awaiting == 4)
		let committed = chromium(["a", "b", "c", "x"], current: 3)
		#expect(timeline.chromiumReported(committed) == .followed)

		#expect(hosts(timeline) == ["a", "b", "c", "W0:spotify", "x"])
		#expect(timeline.items.last?.place == .chromium(3))
		let joined = timeline.joined(committed)
		#expect(joined?.history.map(\.id) == [1, 2, 3, SharedHistory.behindID, 4])

		// Another listed site from x: a second WebKit page, with everything before it listed.
		timeline.cut(after: timeline.current)
		timeline.insertRun(at: timeline.current + 1, url: url("netflix"))
		#expect(hosts(timeline) == ["a", "b", "c", "W0:spotify", "x", "W1:netflix"])
		#expect(timeline.foreignBehind.map(\.item.url.host) == ["x", "spotify", "c", "b", "a"])

		// The first WebKit page, shown again, has both sides.
		timeline.current = 3
		timeline.liveRun = 0
		#expect(timeline.foreignBehind.map(\.item.url.host) == ["c", "b", "a"])
		#expect(timeline.foreignAhead.map(\.item.url.host) == ["x", "netflix"])
	}

	@Test
	internal func aTypedAddressAfterAStepBackLeavesTheEntriesTheStepPassed() {
		// The Chromium page was on a when it closed; the WebKit page comes after c.
		var timeline = chromiumThenWebKit()
		timeline.reopening = (0, url("a"), 3)
		#expect(timeline.chromiumAnchor(ofRun: 0) == 2)
	}

	@Test
	internal func aTypedAddressIsFoundWhenThePageWentOnBeforeItWasReported() {
		var timeline = chromiumThenWebKit()
		timeline.cut(after: timeline.current)
		timeline.appendAwaited(url("x"))
		_ = timeline.chromiumReported(chromium(["a", "b", "c"], current: 2), holding: 2)

		// Reports keep only the newest: the router hears y, a link from x, without hearing x.
		#expect(timeline.chromiumReported(chromium(["a", "b", "c", "x", "y"], current: 4)) == .followed)

		#expect(hosts(timeline) == ["a", "b", "c", "W0:spotify", "x", "y"])
		#expect(timeline.awaiting == nil)
		#expect(timeline.current == 5)
		#expect(timeline.joined(chromium(["a", "b", "c", "x", "y"], current: 4))?.history.map(\.id) == [
			1, 2, 3, SharedHistory.behindID, 4, 5,
		])
	}

	@Test
	internal func aNewNavigationInChromiumDropsEverythingAfterIt() {
		var timeline = chromiumThenWebKit()
		timeline.cut(after: timeline.current)
		timeline.appendAwaited(url("x"))
		_ = timeline.chromiumReported(chromium(["a", "b", "c", "x"], current: 3))

		// Back to b within Chromium, then a link: c, the WebKit page and x go.
		_ = timeline.chromiumReported(chromium(["a", "b", "c", "x"], current: 1))
		#expect(timeline.current == 1)
		_ = timeline.chromiumReported(.init(
			url: url("y"),
			history: [
				.init(id: 1, url: url("a"), title: "a", isCurrent: false),
				.init(id: 2, url: url("b"), title: "b", isCurrent: false),
				.init(id: 9, url: url("y"), title: "y", isCurrent: true),
			]
		))
		#expect(hosts(timeline) == ["a", "b", "y"])
		#expect(timeline.sessions.isEmpty)
		#expect(timeline.current == 2)
	}

	@Test
	internal func aListedSiteChromiumReachedItselfIsItsWebKitPage() {
		// Home, then the player Chromium followed a link to, then a page after it.
		var timeline = SharedHistory.Timeline(chromium: chromium(["home", "player", "after"], current: 1))
		let run = timeline.standIn(at: 1, url: url("player"))
		#expect(hosts(timeline) == ["home", "W0:player", "after"])
		#expect(timeline.foreignBehind.map(\.item.url.host) == ["home"])
		#expect(timeline.foreignAhead.map(\.item.url.host) == ["after"])

		// Back to home in Chromium; its own Forward reaches the player's entry again.
		timeline.current = 0
		timeline.liveRun = nil
		_ = timeline.chromiumReported(chromium(["home", "player", "after"], current: 0))
		#expect(timeline.joined(chromium(["home", "player", "after"], current: 0))?.history.map(\.id) == [
			1,
			SharedHistory.aheadID,
			3,
		])
		#expect(timeline.chromiumReported(chromium(["home", "player", "after"], current: 1, isLoading: true)) == .standIn(run: run))
	}

	@Test
	internal func aPageWithoutItsHistoryKeepsOnlyTheEntryItOpens() {
		var timeline = chromiumThenWebKit()

		// A private window: Chromium reopens at b afresh.
		timeline.current = 1
		timeline.liveRun = nil
		timeline.loseChromium(keeping: 1)
		#expect(hosts(timeline) == ["b", "W0:spotify"])
		#expect(timeline.awaiting == 0)

		_ = timeline.chromiumReported(chromium(["b"], current: 0))
		#expect(timeline.items.first?.place == .chromium(0))
		#expect(timeline.joined(chromium(["b"], current: 0))?.canGoForward == true)
	}
}
