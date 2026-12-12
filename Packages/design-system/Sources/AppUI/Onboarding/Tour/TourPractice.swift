import Foundation

/// A presentation snapshot of the tour's sandbox. It carries only identifiers for
/// built-in samples. Text entered in either search field stays in that view.
public struct TourPractice: Equatable, Sendable {
	public typealias Tab = TourSample.Tab

	/// Stable identifiers for the sample stories. Filtering text never leaves the field.
	public enum CommandPage: String, CaseIterable, Sendable {
		case release
		case field
		case bookmarks
		case color
		case weekend
		case essays
		case reading
		case design
	}

	public enum Profile: Int, CaseIterable, Sendable {
		case personal
		case work
		case incognito
	}

	public enum Sidebar: Sendable {
		case visible
		case hidden
		case restored
	}

	public struct Pair: Equatable, Sendable {
		public let left: Tab
		public let right: Tab

		public init(
			left: Tab,
			right: Tab
		) {
			self.left = left
			self.right = right
		}

		public func contains(_ tab: Tab?) -> Bool {
			tab == left || tab == right
		}
	}

	public enum Action: Equatable, Sendable {
		case confirm
		case dismiss
		case toggleSidebar
		case select(Tab)
		case close(Tab)
		case reopen
		case restore
		case newTab
		case move([Tab], beside: Tab?, after: Bool)
		case pinTab(Bool)
		case drop(Tab, onto: Tab)
		case incorrectClick
		case peek
		case split
		case separate
		case openCommand
		case highlight(CommandPage?, keyboard: Bool)
		case choose(CommandPage)
		case selectPage(CommandPage)
		case openRunway
		case highlightProfile(Profile?, keyboard: Bool)
		case openWindow(Profile)
		case focusMessage
		case bringForward
		case togglePin
		case togglePicture
		case closeWindow
	}

	public var sidebar: Sidebar
	public var tabs: [Tab]
	public var closed: [Tab]
	public var selected: Tab?
	public var peeking: Bool
	public var corrections: Int
	public var pair: Pair?
	public var commandVisible: Bool
	public var highlighted: CommandPage?
	public var chosen: CommandPage
	public var switched: Bool
	public var didPeek: Bool
	public var invalidSelections: Int
	public var choosingProfile: Bool
	public var profile: Profile?
	public var window: Profile?
	public var pinned: Bool
	public var messageFocused: Bool
	public var recalled: Bool
	public var picture: Bool
	public var completed: Bool

	public init(demo: TourDemo) {
		self.sidebar = demo == .peek ? .visible : .restored
		self.tabs = Tab.allCases
		self.closed = []
		self.selected = .plan
		self.peeking = false
		self.corrections = 0
		self.pair = nil
		self.commandVisible = false
		self.highlighted = nil
		self.chosen = .release
		self.switched = false
		self.didPeek = false
		self.invalidSelections = 0
		self.choosingProfile = false
		self.profile = nil
		self.window = nil
		self.pinned = demo == .littleArx
		self.messageFocused = false
		self.recalled = false
		self.picture = false
		self.completed = false
	}

	public var activePair: Pair? {
		guard let pair, pair.contains(selected) else { return nil }
		return pair
	}

	public var canPeek: Bool {
		sidebar == .restored && switched && selected == .sidebarWidth && activePair == nil && !peeking
	}

	public var behind: Bool {
		window != nil && messageFocused && !pinned && !picture
	}
}
