import AppUI
import _ComposableArchitecture

/// Short, optional exercises on sample data. Continue and Skip stay available
/// even before an exercise is complete. Plain Return belongs to the exercise.
@Reducer
public struct OnboardingTour {
	public init() {}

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
			practice.commandVisible || practice.choosingProfile
		}

		public var handlesEscape: Bool {
			handlesReturn || practice.peeking || practice.window != nil
		}

		public var canAdvanceWithReturn: Bool {
			page != nil && practice.completed && !practice.peeking && !handlesReturn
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
		case commandBar
		case peek
		case littleArx

		public var demo: TourDemo {
			switch self {
			case .peek: .peek
			case .commandBar: .commandBar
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
		switch page {
		case .commandBar: practiceCommand(action)
		case .peek: practiceTabs(action)
		case .littleArx: practiceWindow(action)
		}
	}

	private mutating func practiceTabs(_ action: Action) {
		guard sidebar != .hidden || action == .toggleSidebar || peeking || activePair != nil else { return }
		if action != .incorrectClick { corrections = 0 }
		switch action {
		case .toggleSidebar:
			sidebar = sidebar == .hidden ? .restored : .hidden

		case let .select(tab):
			selectTab(tab)

		case let .close(tab):
			guard let index = tabs.firstIndex(of: tab) else { return }
			if tab == .sidebarWidth { pinned = false }
			closed.append(tabs.remove(at: index))
			if let pair, pair.contains(tab) {
				if selected == tab { selected = tab == pair.left ? pair.right : pair.left }
				self.pair = nil
			} else if selected == tab {
				selected = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)]
			}
			if selected != .sidebarWidth { peeking = false }

		case .reopen:
			if let last = closed.last { selectTab(last) }

		case .restore:
			self = .init(demo: .peek)

		case .newTab:
			selected = nil
			peeking = false

		case let .move(moving, target, after):
			guard
				!moving.isEmpty,
				moving.allSatisfy(tabs.contains),
				Set(moving).count == moving.count
			else { return }
			var rest = tabs.filter { !moving.contains($0) }
			if let target {
				guard let index = rest.firstIndex(of: target) else { return }
				rest.insert(contentsOf: moving, at: after ? index + 1 : index)
			} else {
				if moving.contains(.sidebarWidth) { pinned = false }
				rest.append(contentsOf: moving)
			}
			tabs = rest

		case let .pinTab(value):
			if tabs.contains(.sidebarWidth) { pinned = value }

		case let .drop(tab, target):
			guard
				tab != target,
				tabs.contains(tab),
				tabs.contains(target),
				pair?.contains(target) != true
			else { return }
			join(left: target, right: tab)

		case .incorrectClick:
			if canPeek { corrections += 1 }

		case .peek:
			guard canPeek else { return }
			peeking = true
			didPeek = true

		case .split:
			guard peeking else { return }
			join(left: .sidebarWidth, right: .peekSpec)

		case .separate:
			if let activePair { selectTab(activePair.left) }
			pair = nil
			peeking = false

		case .dismiss:
			if peeking { selectTab(.sidebarWidth) }

		default:
			break
		}
	}

	private mutating func selectTab(_ tab: Tab) {
		if sidebar == .restored, tab == .sidebarWidth { switched = true }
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
		if didPeek { completed = true }
	}

	private mutating func practiceCommand(_ action: Action) {
		switch action {
		case .openCommand:
			guard !commandVisible else { return }
			commandVisible = true
			highlighted = .release

		case let .highlight(page, _):
			if commandVisible { highlighted = page }

		case let .choose(page):
			guard commandVisible else { return }
			chosen = page
			commandVisible = false
			completed = true

		case .confirm:
			guard commandVisible else { return }
			guard let highlighted else {
				invalidSelections += 1
				return
			}
			practiceCommand(.choose(highlighted))

		case .dismiss:
			commandVisible = false

		case let .selectPage(page):
			if completed && !commandVisible { chosen = page }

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
			guard choosingProfile else { return }
			guard let profile else {
				invalidSelections += 1
				return
			}
			practiceWindow(.openWindow(profile))

		case let .openWindow(option):
			if window == nil {
				pinned = true
				recalled = false
				picture = false
			}
			messageFocused = false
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
			if behind { recalled = true }
			picture.toggle()
			messageFocused = false

		case .dismiss:
			if picture { picture = false }
			else if choosingProfile { choosingProfile = false }
			else { practiceWindow(.closeWindow) }

		case .closeWindow:
			self = .init(demo: .littleArx)

		default:
			break
		}
	}
}
