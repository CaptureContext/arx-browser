import Foundation

/// How hard Arx saves memory for hidden tabs (DEV-1539), from Settings › Advanced › Memory.
///
/// The lighter levels keep hidden pages running and drawn, so coming back to one shows it at
/// once, and cost memory for it. ``TabUnloadDelay`` and ``TabUnloadPressureGrace`` say when a
/// hidden tab unloads at every level: a level only decides what happens to it before that.
public enum MemoryOptimization: String, CaseIterable, Codable, Sendable {
	/// Nothing saves memory before a hidden tab unloads: every one stays running, and the ones
	/// likely to be shown next stay drawn, until the Mac runs critically low on memory.
	case none

	/// Hidden tabs stay running and drawn for ``softInterval``, and the main ones for as long as
	/// they're loaded, until the Mac starts running low on memory.
	case soft

	/// Hidden tabs may unload. A picture of each stands in for it until its page draws again.
	case regular

	/// No pictures, and Chromium freezes hidden tabs as it likes. Chromium can't unload Arx's
	/// tabs on its own, so Arx's unloading rows still apply.
	case chromium

	public static let `default`: Self = .regular

	/// PROVISIONAL (DEV-1539): how long ``soft`` keeps any hidden tab running and drawn.
	public static let softInterval: TimeInterval = 30 * 60

	/// PROVISIONAL (DEV-1539): the most hidden pages kept drawn at once. Each holds
	/// window-sized graphics buffers, so past these a page draws again when it's shown.
	public static let maximumDrawnPages: Int = 12

	/// Whether a picture of a hidden page stands in for it until it draws again.
	public var showsPagePictures: Bool { self != .chromium }

	/// Whether hidden pages keep what they last drew, so showing one needs no new frame.
	public var keepsPagesDrawn: Bool {
		switch self {
		case .none, .soft: true
		case .regular, .chromium: false
		}
	}

	/// Whether the main tabs (``PageKeepPlan/mainTabs``) are kept running and never unload.
	public var keepsMainTabs: Bool { self != .chromium }

	/// Whether only critical memory pressure ends what the level keeps, not a first warning.
	public var keepsPagesUntilCriticalPressure: Bool { self == .none }
}

/// Which hidden pages the engine keeps ready (DEV-1539): out of Chromium's freezing, which
/// otherwise stops background tabs beyond the five last shown or opened, and still drawn.
public struct PageKeepPlan: Equatable, Sendable {
	/// Every page keeps running, whatever ``running`` lists.
	public var keepsAllRunning: Bool

	/// Pages kept out of freezing.
	public var running: Set<Tab.ID>

	/// Pages that keep their last frame while hidden.
	public var drawn: Set<Tab.ID>

	public init(
		keepsAllRunning: Bool = false,
		running: Set<Tab.ID> = [],
		drawn: Set<Tab.ID> = []
	) {
		self.keepsAllRunning = keepsAllRunning
		self.running = running
		self.drawn = drawn
	}

	public func keepsRunning(_ id: Tab.ID) -> Bool {
		keepsAllRunning || running.contains(id)
	}

	/// What a level keeps.
	///
	/// - Parameters:
	///   - mainTabs: each space's selected tab, the other panes of its split, and every Peek's
	///     page: what the person sees next when they change tabs or spaces.
	///   - recent: other hidden tabs, the last hidden first. ``MemoryOptimization/soft`` is given
	///     only those hidden within its interval.
	///   - isShortOfMemory: the system reports memory pressure the level gives way to
	///     (``MemoryOptimization/keepsPagesUntilCriticalPressure``). Nothing is kept drawn then,
	///     and ``MemoryOptimization/soft`` keeps only the main tabs running.
	public static func plan(
		for level: MemoryOptimization,
		mainTabs: Set<Tab.ID>,
		recent: [Tab.ID],
		isShortOfMemory: Bool
	) -> Self {
		guard level.keepsMainTabs else { return .init() }

		var plan = Self(keepsAllRunning: level == .none, running: mainTabs)
		if level == .soft, !isShortOfMemory { plan.running.formUnion(recent) }
		guard level.keepsPagesDrawn, !isShortOfMemory else { return plan }

		// The main tabs come first, then the last hidden, up to the most kept at once.
		let main = mainTabs.sorted { $0.rawValue.uuidString < $1.rawValue.uuidString }
		let others = recent.filter { !mainTabs.contains($0) }
		plan.drawn = Set((main + others).prefix(MemoryOptimization.maximumDrawnPages))
		return plan
	}
}

extension BrowserOrganization {
	/// Each space's selected tab with the other panes of the split it's in (DEV-1539): what a
	/// space shows when it's opened next.
	public var tabsSpacesShow: Set<Tab.ID> {
		var ids: Set<Tab.ID> = []
		for case let selected? in spaces.map(\.selectedTabID) {
			ids.insert(selected)
			if !splits.isEmpty, let split = split(containing: selected) { ids.formUnion(split.tabIDs) }
		}
		return ids
	}
}
