import BrowserCore
import Foundation

/// One tab's history across its two engines (DEV-1293). A tab shows one engine's page at a time,
/// and the other engine's page is closed, so the router keeps the whole history in order, as a
/// `Timeline`, and offers every entry of the other engine as Back or Forward from the page shown,
/// in the history list as well.
///
/// The entries it adds have ids far outside both engines' own: WebKit numbers its entries by
/// their offset from the current one and Chromium by small positive ids.
internal enum SharedHistory {
	/// The first entry ahead of the shown page's own; the next ones count up from it.
	internal static let aheadID: Int = 1 << 40

	/// The first entry behind the shown page's own; the earlier ones count down from it.
	internal static let behindID: Int = -(1 << 40)

	/// How far ahead (0 for the nearest) an entry id is, nil for an id of the engine's own.
	internal static func aheadIndex(_ id: Int) -> Int? {
		id >= aheadID ? id - aheadID : nil
	}

	/// How far behind (0 for the nearest) an entry id is, nil for an id of the engine's own.
	internal static func behindIndex(_ id: Int) -> Int? {
		id <= behindID ? behindID - id : nil
	}

	/// Whether an entry id is one the router added for the other engine.
	internal static func isShared(_ id: Int) -> Bool {
		aheadIndex(id) != nil || behindIndex(id) != nil
	}

	/// An entry of the other engine's (or another WebKit page's), as the page shown lists it.
	internal struct Foreign: Equatable {
		internal var url: URL
		internal var title: String

		internal init(
			url: URL,
			title: String
		) {
			self.url = url
			self.title = title
		}
	}

	/// A WebKit page's history, kept while the tab shows another page.
	internal struct WebKitSession {
		/// WebKit's own saved back and forward list (`WKWebView.interactionState`); nil when it
		/// had none, and the page then loads its entry's address afresh.
		internal var state: Any?

		/// WebKit's entries in order, as its `navigation.history` listed them.
		internal var entries: [BrowserNavigation.Entry]

		/// The index of the entry it showed.
		internal var current: Int

		/// The index of its last entry in the tab's history: WebKit may have more after it, which
		/// a page of the other engine took the place of.
		internal var boundary: Int

		internal init(
			state: Any?,
			entries: [BrowserNavigation.Entry],
			current: Int,
			boundary: Int? = nil
		) {
			self.state = state
			self.entries = entries
			self.current = current
			self.boundary = boundary ?? max(entries.count - 1, current)
		}
	}

	/// Where an entry of the tab's history lives.
	internal enum Place: Equatable {
		/// An entry of the tab's one Chromium history, by its index there.
		case chromium(Int)

		/// An entry of a WebKit page the tab showed (a run), by its index in that page's entries.
		case webKit(run: Int, entry: Int)

		internal var run: Int? {
			if case let .webKit(run, _) = self { run } else { nil }
		}

		internal var chromiumIndex: Int? {
			if case let .chromium(index) = self { index } else { nil }
		}
	}

	internal struct Item: Equatable {
		internal var place: Place
		internal var url: URL
		internal var title: String

		internal init(
			place: Place,
			url: URL,
			title: String
		) {
			self.place = place
			self.url = url
			self.title = title
		}

		internal var foreign: Foreign { .init(url: url, title: title) }
	}

	/// What a Chromium report means for the tab.
	internal enum ChromiumReport: Equatable {
		/// The timeline follows the page.
		case followed

		/// The page shows the entry that stands for a WebKit page (a listed site it reached itself),
		/// which shows instead.
		case standIn(run: Int)
	}

	/// The tab's whole history in order, across its engines (DEV-1293).
	///
	/// Chromium keeps one history for the tab: its page closes when the tab shows WebKit, saves its
	/// entries, and reopens with them, so every Chromium entry stays reachable by stepping from the
	/// entry it reopens at. Each WebKit page the tab showed is a run of entries between two of them,
	/// kept as its `WebKitSession` while another page shows. Chromium may have entries the timeline
	/// doesn't list: one a WebKit page stands for, and ones a new navigation left behind.
	internal struct Timeline {
		internal var items: [Item] = []

		/// The position of the entry the tab shows; -1 before it has one.
		internal var current: Int = -1

		/// The WebKit run the tab shows, nil while it shows Chromium.
		internal var liveRun: Int?

		/// Each run's saved history; the live one's is stale until it's saved again.
		internal var sessions: [Int: WebKitSession] = [:]

		/// Chromium entries that stand for a run: a listed site the Chromium page reached itself
		/// shows its WebKit page instead.
		internal var standIns: [Int: Int] = [:]

		/// Chromium's history ids by index, as it last reported them; empty until a page that
		/// (re)opened has reported.
		internal var chromiumIDs: [Int] = []

		/// Where the closed Chromium page reopens with its saved history: the entry it showed, its
		/// address, and how many entries it had.
		internal var reopening: (index: Int, url: URL, count: Int)?

		/// The position of an entry the Chromium page is on its way to by a new navigation (an
		/// address typed in WebKit, or one a page that lost its history opens): it takes the index
		/// of the entry Chromium shows at its address.
		internal var awaiting: Int?
		private var nextRun: Int = 0

		internal init() {}

		/// The history of a Chromium page the tab shows before it ever crossed. A page that reports
		/// no entries yet is its address.
		internal init(chromium navigation: BrowserNavigation?) {
			guard let navigation else { return }
			guard !navigation.history.isEmpty else {
				guard let url = navigation.url, url.hasWebScheme else { return }
				items = [.init(place: .chromium(0), url: url, title: navigation.title)]
				current = 0
				return
			}
			chromiumIDs = navigation.history.map(\.id)
			items = navigation.history.enumerated().map { index, entry in
				.init(place: .chromium(index), url: entry.url, title: entry.title)
			}
			current = navigation.history.firstIndex(where: \.isCurrent) ?? items.count - 1
		}

		/// Where a Chromium page showing `navigation` reopens once it closes: the entry it shows, or
		/// its address while it reports no entries yet.
		internal static func reopening(of navigation: BrowserNavigation) -> (index: Int, url: URL, count: Int)? {
			if let index = navigation.history.firstIndex(where: \.isCurrent) {
				return (index, navigation.history[index].url, navigation.history.count)
			}
			guard navigation.history.isEmpty, let url = navigation.url, url.hasWebScheme else { return nil }
			return (0, url, 1)
		}

		// MARK: Positions

		internal func item(at position: Int) -> Item? {
			items.indices.contains(position) ? items[position] : nil
		}

		internal func position(ofChromium index: Int) -> Int? {
			items.firstIndex { $0.place == .chromium(index) }
		}

		/// The positions of a run's entries, which are always together.
		internal func range(ofRun run: Int) -> ClosedRange<Int>? {
			guard
				let first = items.firstIndex(where: { $0.place.run == run }),
				let last = items.lastIndex(where: { $0.place.run == run })
			else { return nil }

			return first ... last
		}

		/// Whether an entry is the shown page's own: Chromium's while it shows, or the live run's.
		internal func isOwn(_ place: Place) -> Bool {
			switch place {
			case .chromium: liveRun == nil
			case let .webKit(run, _): run == liveRun
			}
		}

		/// The other pages' entries behind the current one, nearest first, with their positions.
		internal var foreignBehind: [(position: Int, item: Item)] {
			guard current > 0 else { return [] }
			return items[..<current].enumerated().reversed()
				.filter { !isOwn($0.element.place) }
				.map { ($0.offset, $0.element) }
		}

		/// The other pages' entries ahead of the current one, nearest first, with their positions.
		internal var foreignAhead: [(position: Int, item: Item)] {
			guard current >= 0, current + 1 < items.count else { return [] }
			return items.enumerated().dropFirst(current + 1)
				.filter { !isOwn($0.element.place) }
				.map { ($0.offset, $0.element) }
		}

		/// The position an id of the router's (`behindID`, `aheadID`) stands for.
		internal func position(ofShared id: Int) -> Int? {
			if let index = SharedHistory.behindIndex(id) {
				let behind = foreignBehind
				return behind.indices.contains(index) ? behind[index].position : nil
			}
			if let index = SharedHistory.aheadIndex(id) {
				let ahead = foreignAhead
				return ahead.indices.contains(index) ? ahead[index].position : nil
			}
			return nil
		}

		/// The last Chromium index before a run: a new address typed in that run goes after it in
		/// Chromium's history. Never the entry a run stands for, a listed site Chromium would load.
		internal func chromiumAnchor(ofRun run: Int) -> Int? {
			range(ofRun: run).flatMap { range in
				items[..<range.lowerBound].compactMap(\.place.chromiumIndex).max()
			}
		}

		// MARK: Editing

		/// Drops every entry after `position`, as a new navigation from there does.
		internal mutating func cut(after position: Int) {
			guard position + 1 < items.count else { return }
			items.removeSubrange((max(position, -1) + 1)...)
			if current >= items.count { current = items.count - 1 }
			if let awaiting, awaiting >= items.count { self.awaiting = nil }
			tidy()
		}

		/// Starts a WebKit run at `position` (after the entries before it), standing for its first
		/// address until the page reports its entries; it becomes the live run.
		@discardableResult
		internal mutating func insertRun(
			at position: Int,
			url: URL,
			title: String = ""
		) -> Int {
			let run = nextRun
			nextRun += 1
			let position = min(max(position, 0), items.count)
			items.insert(.init(place: .webKit(run: run, entry: 0), url: url, title: title), at: position)
			if let awaiting, awaiting >= position { self.awaiting = awaiting + 1 }
			current = position
			liveRun = run
			return run
		}

		/// Starts a WebKit run in place of the Chromium entry at `position`, which stands for it: the
		/// Chromium page reached a listed site itself, and reaching that entry again shows the run.
		@discardableResult
		internal mutating func standIn(
			at position: Int,
			url: URL
		) -> Int {
			let index = items[position].place.chromiumIndex
			let title = items[position].title
			items.remove(at: position)
			if let awaiting, awaiting > position { self.awaiting = awaiting - 1 }
			let run = insertRun(at: position, url: url, title: title)
			if let index { standIns[index] = run }
			return run
		}

		/// Appends an entry Chromium is on its way to (an address it navigates to), and shows it.
		internal mutating func appendAwaited(
			_ url: URL,
			title: String = ""
		) {
			items.append(.init(place: .chromium(-1), url: url, title: title))
			awaiting = items.count - 1
			current = items.count - 1
			liveRun = nil
		}

		/// Keeps only `keeping` of the Chromium entries (when the page can't come back with its
		/// history, as a private window's), which waits for the address it opens.
		internal mutating func loseChromium(keeping position: Int?) {
			let kept = position.flatMap { items.indices.contains($0) ? items[$0] : nil }
			var result: [Item] = []
			var newCurrent = -1
			var newAwaiting: Int?
			for (offset, item) in items.enumerated() {
				let isKept = offset == position
				guard item.place.chromiumIndex == nil || isKept else { continue }
				if offset == current { newCurrent = result.count }
				if isKept {
					newAwaiting = result.count
					result.append(.init(place: .chromium(-1), url: item.url, title: item.title))
				} else {
					result.append(item)
				}
			}
			items = result
			current = newCurrent >= 0 ? newCurrent : (newAwaiting ?? items.count - 1)
			awaiting = kept == nil ? nil : newAwaiting
			standIns = [:]
			chromiumIDs = []
			reopening = nil
			tidy()
		}

		/// Keeps the entries `transform` returns, following the current and awaited ones.
		private mutating func remap(_ transform: (Int, Item) -> Item?) {
			var result: [Item] = []
			var newCurrent: Int?
			var newAwaiting: Int?
			for (offset, item) in items.enumerated() {
				guard let kept = transform(offset, item) else {
					if offset == current, newCurrent == nil { newCurrent = max(result.count - 1, 0) }
					continue
				}
				if offset == current { newCurrent = result.count }
				if offset == awaiting { newAwaiting = result.count }
				result.append(kept)
			}
			items = result
			current = items.isEmpty ? -1 : min(newCurrent ?? current, items.count - 1)
			awaiting = newAwaiting
		}

		/// Forgets runs no entry belongs to any more.
		private mutating func tidy() {
			let runs = Set(items.compactMap(\.place.run))
			sessions = sessions.filter { runs.contains($0.key) }
			standIns = standIns.filter { runs.contains($0.value) }
			if let liveRun, !runs.contains(liveRun) { self.liveRun = nil }
		}

		// MARK: Reports

		/// The live run's page reported its own entries (`entries`, without the shared ones).
		internal mutating func webKitReported(
			run: Int,
			entries: [BrowserNavigation.Entry]
		) {
			guard let range = range(ofRun: run), !entries.isEmpty else { return }
			let replacement = entries.enumerated().map { index, entry in
				Item(place: .webKit(run: run, entry: index), url: entry.url, title: entry.title)
			}
			items.replaceSubrange(range, with: replacement)
			let shift = replacement.count - range.count
			if let awaiting, awaiting > range.upperBound { self.awaiting = awaiting + shift }
			current = range.lowerBound + (entries.firstIndex(where: \.isCurrent) ?? 0)
		}

		/// The Chromium page reported `navigation`. `holding` is an entry it's stepping away from,
		/// which the tab doesn't show any more.
		internal mutating func chromiumReported(
			_ navigation: BrowserNavigation,
			holding: Int? = nil
		) -> ChromiumReport {
			let history = navigation.history
			guard !history.isEmpty, let shown = history.firstIndex(where: \.isCurrent) else { return .followed }
			let ids = history.map(\.id)

			// The address it was on its way to is an entry now: the one it shows, or one before it
			// when the page went on before this report (reports keep only the newest).
			if let awaiting, items.indices.contains(awaiting) {
				let url = items[awaiting].url
				let floor = items[..<awaiting].compactMap(\.place.chromiumIndex).max() ?? -1
				let reached = history.indices.first { index in
					index > floor && index != holding && history[index].url == url
						&& (index != shown || navigation.url == url)
				}
				guard let reached, shown >= reached else {
					chromiumIDs = ids
					return .followed
				}
				remap { offset, item in
					if offset == awaiting { return Item(place: .chromium(reached), url: item.url, title: history[reached].title) }
					if let index = item.place.chromiumIndex, index >= reached { return nil }
					return item
				}
				self.awaiting = nil
				standIns = standIns.filter { $0.key < reached }
				liveRun = nil
				tidy()

				// Entries after it are new pages it went on to.
				chromiumIDs = Array(ids[...reached])
			}

			if chromiumIDs.isEmpty {
				adopt(history)
			} else {
				let common = zip(chromiumIDs, ids).prefix { $0 == $1 }.count
				if common < ids.count || common < chromiumIDs.count {
					// A new navigation from the entry before `common` replaced what came after it.
					replace(from: common, with: history)
				} else {
					refreshTitles(history)
				}
			}
			chromiumIDs = ids
			guard shown != holding else { return .followed }

			if let position = position(ofChromium: shown) {
				current = position
				liveRun = nil
				return .followed
			}
			if let run = standIns[shown], range(ofRun: run) != nil { return .standIn(run: run) }

			// An entry the timeline left out (Chromium's own list reaches it): the history goes on
			// from there, as if the page had navigated to it.
			replace(from: shown, with: history)
			current = position(ofChromium: shown) ?? current
			liveRun = nil
			return .followed
		}

		/// A reopened page's history: entries that came back keep their place, others are gone.
		private mutating func adopt(_ history: [BrowserNavigation.Entry]) {
			let awaiting = awaiting
			remap { offset, item in
				guard let index = item.place.chromiumIndex, offset != awaiting else { return item }
				guard history.indices.contains(index), history[index].url == item.url else { return nil }
				return .init(place: item.place, url: item.url, title: history[index].title)
			}
			standIns = standIns.filter { history.indices.contains($0.key) }
			tidy()
		}

		private mutating func refreshTitles(_ history: [BrowserNavigation.Entry]) {
			for offset in items.indices {
				guard let index = items[offset].place.chromiumIndex, history.indices.contains(index) else { continue }
				items[offset].title = history[index].title
			}
		}

		/// Chromium's entries from `index` on are new: everything after the entry before them goes,
		/// WebKit runs included, and they follow it.
		private mutating func replace(
			from index: Int,
			with history: [BrowserNavigation.Entry]
		) {
			let cut = items.lastIndex { item in
				if let chromium = item.place.chromiumIndex { return chromium < index }
				if let run = item.place.run, let standIn = standIns.first(where: { $0.value == run })?.key {
					return standIn < index
				}
				return false
			} ?? -1
			items.removeSubrange((cut + 1)...)
			standIns = standIns.filter { $0.key < index }
			let start = max(index, 0)
			if start < history.count {
				items += history[start...].enumerated().map { offset, entry in
					.init(place: .chromium(start + offset), url: entry.url, title: entry.title)
				}
			}
			if current >= items.count { current = items.count - 1 }
			tidy()
		}

		// MARK: Lists

		/// A Chromium page's navigation with every other entry of the tab's history in its place.
		/// Nil when the timeline doesn't follow the page yet.
		internal func joined(_ navigation: BrowserNavigation) -> BrowserNavigation? {
			let history = navigation.history
			guard
				liveRun == nil,
				!chromiumIDs.isEmpty,
				let shown = history.firstIndex(where: \.isCurrent),
				position(ofChromium: shown) == current
			else { return nil }

			// The router's ids count out from the current entry, nearest first.
			let behind = foreignBehind.enumerated().map { ($0.element.position, SharedHistory.behindID - $0.offset) }
			let ahead = foreignAhead.enumerated().map { ($0.element.position, SharedHistory.aheadID + $0.offset) }
			let sharedIDs = Dictionary(uniqueKeysWithValues: behind + ahead)
			var joined: [BrowserNavigation.Entry] = []
			for (offset, item) in items.enumerated() {
				switch item.place {
				case let .chromium(index):
					guard history.indices.contains(index) else { continue }
					joined.append(history[index])
				case .webKit:
					guard let id = sharedIDs[offset] else { continue }
					joined.append(.init(id: id, url: item.url, title: item.title, isCurrent: false))
				}
			}
			let currentIndex = joined.firstIndex(where: \.isCurrent) ?? 0

			var navigation = navigation
			navigation.history = joined
			navigation.canGoBack = currentIndex > 0
			navigation.canGoForward = currentIndex < joined.count - 1
			return navigation
		}
	}
}
