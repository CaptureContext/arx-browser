import AppUI
import _ComposableArchitecture

/// Short, optional exercises on sample data. Continue and Skip stay available
/// even before an exercise is complete. Plain Return belongs to the exercise.
@Reducer
public struct OnboardingTour {
	@ObservableState
	public struct State: Equatable, Sendable {
		/// The tour's pages, in order.
		public var pages: [Page]

		/// The index of the visible page in `pages`.
		public var index: Int
		public var practice: TourPractice

		public init(
			pages: [Page] = Page.allCases,
			index: Int = 0
		) {
			self.pages = pages
			self.index = index
			self.practice = .init(demo: pages.indices.contains(index) ? pages[index].demo : .peek)
		}

		/// The visible page.
		public var page: Page? {
			pages.indices.contains(index) ? pages[index] : nil
		}

		public var isOnFirstPage: Bool { index <= 0 }

		public var isOnLastPage: Bool { index >= pages.count - 1 }

		/// Return chooses a sample while either picker is up, including an
		/// empty one, so a failed search can never skip a lesson.
		public var handlesReturn: Bool {
			!practice.watching && (practice.commandVisible || practice.choosingProfile)
		}

		public var handlesEscape: Bool {
			practice.watching || handlesReturn || practice.peeking || practice.window != nil
		}

		public var canAdvanceWithReturn: Bool {
			page != nil && practice.completed && !practice.watching && !handlesReturn
		}

		/// Shows the next page, or returns `false` on the last one.
		public mutating func showNext() -> Bool {
			guard !isOnLastPage else { return false }

			index += 1
			practice = .init(demo: page?.demo ?? .peek)
			return true
		}

		/// Shows the previous page, or returns `false` on the first one.
		public mutating func showPrevious() -> Bool {
			guard !isOnFirstPage else { return false }

			index -= 1
			practice = .init(demo: page?.demo ?? .peek)
			return true
		}

		/// Shows the last page, for coming back to the tour from the step after it.
		public mutating func showLast() {
			index = max(0, pages.count - 1)
			practice = .init(demo: page?.demo ?? .peek)
		}
	}

	/// A tour page, named after the part of Arx its demo shows.
	public enum Page: String, CaseIterable, Equatable, Sendable {
		case peek
		case splitView
		case commandBar
		case chats
		case littleArx

		public var demo: TourDemo {
			switch self {
			case .peek: .peek
			case .splitView: .splitView
			case .commandBar: .commandBar
			case .chats: .chats
			case .littleArx: .littleArx
			}
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(ObservationAction<Observation>)

		@CasePathable
		public enum UI: Sendable {
			case practice(Page, TourPractice.Action)
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {}

		@CasePathable
		public enum Observation: Equatable, Sendable {}
	}

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.practice) { state, input in
			let (page, action) = input

			// An outgoing view may still be finishing a drag or losing focus.
			guard state.page == page else { return .none }
			state.practice.apply(action, on: page)
			return .none
		}
	}
}

extension TourPractice {
	fileprivate mutating func apply(
		_ action: Action,
		on page: OnboardingTour.Page
	) {
		if action == .toggleDemo || (watching && action == .dismiss) {
			if !watching {
				if commandVisible { highlighted = Tab.allCases.first }
				if choosingProfile { profile = .personal }
			}
			watching.toggle()
			return
		}
		guard !watching else { return }

		switch page {
		case .peek, .splitView: practiceTabs(action, allowSplit: page == .splitView)
		case .commandBar: practiceCommand(action)
		case .littleArx: practiceWindow(action)
		case .chats: break
		}
	}

	private mutating func practiceTabs(
		_ action: Action,
		allowSplit: Bool
	) {
		guard sidebar != .hidden || action == .toggleSidebar || peeking || activePair != nil else { return }
		if action != .incorrectClick { corrections = 0 }
		switch action {
		case .toggleSidebar:
			sidebar = sidebar == .hidden ? .restored : .hidden

		case let .select(tab):
			selectTab(tab)
			if let activePair, tab == activePair.left { completed = true }

		case let .close(tab):
			guard let index = tabs.firstIndex(of: tab) else { return }
			closed.append(tabs.remove(at: index))
			if let pair, pair.contains(tab) {
				if selected == tab { selected = tab == pair.left ? pair.right : pair.left }
				self.pair = nil
			} else if selected == tab {
				selected = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)]
			}
			peeking = false

		case .reopen:
			if let last = closed.last { selectTab(last) }

		case .restore:
			self = .init(demo: allowSplit ? .splitView : .peek)

		case .newTab:
			selected = nil
			peeking = false

		case let .move(tab, target, after):
			guard
				tab != target,
				tabs.contains(tab),
				tabs.contains(target)
			else { return }
			tabs.removeAll { $0 == tab }
			guard let index = tabs.firstIndex(of: target) else { return }
			tabs.insert(tab, at: after ? index + 1 : index)

		case let .drop(tab, target):
			guard
				allowSplit,
				tab != target,
				tabs.contains(tab),
				tabs.contains(target)
			else { return }
			join(left: target, right: tab)

		case .incorrectClick:
			if canPeek { corrections += 1 }

		case .peek:
			guard canPeek else { return }
			peeking = true
			if !allowSplit { completed = true }

		case .split:
			guard allowSplit, peeking else { return }
			join(left: .sidebarWidth, right: .peekSpec)

		case .separate:
			if let activePair { selected = activePair.left }
			pair = nil

		case .dismiss:
			peeking = false

		default:
			break
		}
	}

	private mutating func selectTab(_ tab: Tab) {
		if !tabs.contains(tab) {
			closed.removeAll { $0 == tab }
			tabs.append(tab)
		}
		selected = tab
		peeking = false
	}

	private mutating func join(
		left: Tab,
		right: Tab
	) {
		selectTab(right)
		pair = .init(left: left, right: right)
	}

	private mutating func practiceCommand(_ action: Action) {
		switch action {
		case .openCommand:
			commandVisible = true
			highlighted = Tab.allCases.first

		case let .highlight(tab, _):
			if commandVisible { highlighted = tab }

		case let .choose(tab):
			guard commandVisible else { return }
			selected = tab
			commandVisible = false
			completed = true

		case .confirm:
			if let highlighted { practiceCommand(.choose(highlighted)) }

		case .dismiss:
			commandVisible = false

		case let .select(tab):
			if !commandVisible { selected = tab }

		default:
			break
		}
	}

	private mutating func practiceWindow(_ action: Action) {
		switch action {
		case .openRunway:
			profile = window ?? .personal
			choosingProfile = true
			window = nil
			picture = false

		case let .highlightProfile(option, _):
			if choosingProfile { profile = option }

		case .confirm:
			if choosingProfile, let profile { practiceWindow(.openWindow(profile)) }

		case let .openWindow(option):
			if window == nil {
				pinned = true
				messageFocused = false
				recalled = false
			}
			choosingProfile = false
			window = option
			profile = option

		case .focusMessage:
			if window != nil && !picture { messageFocused = true }

		case .bringForward:
			if behind { recalled = true }
			messageFocused = false

		case .togglePin:
			guard window != nil, !picture else { return }
			pinned.toggle()
			if pinned {
				completed = true
			} else {
				messageFocused = false
				recalled = false
			}

		case .togglePicture:
			guard window != nil else { return }
			picture.toggle()
			messageFocused = false

		case .dismiss:
			if picture { picture = false }
			else { practiceWindow(.closeWindow) }

		case .closeWindow:
			self = .init(demo: .littleArx)

		default:
			break
		}
	}
}
