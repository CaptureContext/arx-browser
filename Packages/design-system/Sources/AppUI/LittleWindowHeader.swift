import BrowserCore
import SwiftUI

/// Little Arx's header (DEV-523, DEV-652), which Page PiP's window shares (DEV-1105): the window's
/// buttons or Return to Tab, the history buttons, the centred URL bar with the profile picker in
/// it, and an accessory such as "Open in". The URL bar has the prominent actions, the reading mode
/// button (DEV-1028) and, with a translation offer, a second line (DEV-996). It sits above the
/// page, never over it, and its background is where the window is dragged from.
public struct LittleWindowHeader<
	ProfilePicker: View,
	Accessory: View,
	DragArea: View
>: View {
	/// What sits where a window's close, minimize and zoom buttons are.
	public enum Leading {
		/// Little Arx: the window's own buttons.
		case windowControls

		/// Page PiP: Return to Tab, which moves the page back to its source. Close, which closes the
		/// window and its tab (DEV-1345), sits at the header's trailing corner instead: the more
		/// final action takes the less handy place, and Return to Tab keeps the corner a person
		/// reaches for first. Minimize, which closes the window and leaves the page in its tab
		/// without showing it, sits just before Close (Max, 29 November).
		case returnToTab(() -> Void, minimize: (() -> Void)? = nil, close: (() -> Void)? = nil)
	}

	/// The history buttons after the leading control.
	public enum History {
		/// Little Arx: Back only, and only once there is somewhere to go back to.
		case back((() -> Void)?)

		/// Page PiP: Back and Forward, each shown only while there's somewhere to go (DEV-1395).
		case backAndForward(back: (() -> Void)?, forward: (() -> Void)?)

		/// Which buttons show, for the fade between them.
		fileprivate var shown: [Bool] {
			switch self {
			case let .back(back): [back != nil]
			case let .backAndForward(back, forward): [back != nil, forward != nil]
			}
		}
	}

	private let leading: Leading
	private let keepOnTop: LittleWindowKeepOnTop?
	private let url: URL?
	private let isLoading: Bool
	private let history: History
	private let onActivate: (() -> Void)?
	private let onCopy: () -> Void
	private let readingMode: ReadingModeIndicator?
	private let translation: PageTranslationOfferSource?
	private let profilePicker: ProfilePicker
	private let accessory: Accessory
	private let dragArea: DragArea

	/// - Parameters:
	///   - onActivate: Opens the address for editing; `nil` shows it without editing.
	///   - readingMode: The page's reading mode, when it has an article to show; `nil` keeps
	///     whatever the environment has.
	///   - translation: Translation Available and its popover; `nil` keeps whatever the
	///     environment has.
	///   - keepOnTop: Little Arx's pin right before the URL bar; `nil` shows none.
	///   - dragArea: Fills the header behind its controls, and moves the window.
	public init(
		leading: Leading,
		keepOnTop: LittleWindowKeepOnTop? = nil,
		url: URL?,
		isLoading: Bool,
		history: History,
		onActivate: (() -> Void)?,
		onCopy: @escaping () -> Void,
		readingMode: ReadingModeIndicator? = nil,
		translation: PageTranslationOfferSource? = nil,
		@ViewBuilder profilePicker: () -> ProfilePicker,
		@ViewBuilder accessory: () -> Accessory,
		@ViewBuilder dragArea: () -> DragArea
	) {
		self.leading = leading
		self.keepOnTop = keepOnTop
		self.url = url
		self.isLoading = isLoading
		self.history = history
		self.onActivate = onActivate
		self.onCopy = onCopy
		self.readingMode = readingMode
		self.translation = translation
		self.profilePicker = profilePicker()
		self.accessory = accessory()
		self.dragArea = dragArea()
	}

	public var body: some View {
		HStack(spacing: 6) {
			leadingControl
			historyButtons

			// Right beside the URL bar, whose field it shares the look of (5 Dec).
			pin
			URLBar(
				url: url,
				height: BrowserMetrics.LittleArx.addressHeight,
				centersAddress: true,
				prominentActions: true,
				isLoading: isLoading,
				leading: AnyView(profilePicker),
				onActivate: onActivate,
				onCopy: onCopy
			)
			.transformEnvironment(\.readingModeIndicator) { if let readingMode { $0 = readingMode } }
			.transformEnvironment(\.pageTranslationOffer) { if let translation { $0 = translation } }
			.frame(minWidth: BrowserMetrics.LittleArx.addressMinimumWidth, maxWidth: .infinity)
			.layoutPriority(1)
			accessory
			trailingMinimize
			trailingClose
		}
		.font(.system(size: 12, weight: .medium))
		.foregroundStyle(BrowserTheme.secondary)
		.padding(.horizontal, BrowserMetrics.LittleArx.headerPadding)
		.frame(height: BrowserMetrics.LittleArx.toolbarHeight)
		.background { dragArea }
		.animation(.easeOut(duration: 0.15), value: history.shown)
	}

	/// The window's buttons in a slot of their width, or Return to Tab in its own button's width,
	/// where the window's close button starts, with Back after it as Forward is after Back.
	@ViewBuilder
	private var leadingControl: some View {
		switch leading {
		case .windowControls:
			BrowserWindowControls()
				.frame(
					width: BrowserMetrics.Toolbar.windowControlsWidth,
					height: BrowserMetrics.LittleArx.toolbarHeight
				)
				.padding(.leading, BrowserMetrics.LittleArx.windowControlsInset)

		case let .returnToTab(action, _, _):
			// Media PiP's own return symbol, as a square icon button (DEV-1105).
			Button(action: action) {
				Image(systemName: "pip.exit").font(.system(size: 13, weight: .semibold))
			}
			.buttonStyle(BrowserToolbarButtonStyle())
			.help(String.localized(.appUI.pagePicture.backToTab))
			.accessibilityLabel(String.localized(.appUI.pagePicture.backToTab))
			.accessibilityIdentifier("page-picture-return-to-tab")
		}
	}

	/// Keep Window on Top as a pin (Max, 4 December): pinned, Little Arx floats above other apps'
	/// windows; unpinned, it's a regular window. Right before the URL bar, after Back.
	@ViewBuilder
	private var pin: some View {
		if case .windowControls = leading, let keepOnTop {
			LittleWindowPinButton(keepOnTop: keepOnTop)
		}
	}

	/// Page PiP's Minimize, between the URL bar and Close (Max, 29 November): the window closes
	/// and the page goes back to its tab, which stays where it is, unselected. The symbol is
	/// Media PiP's Minimize.
	@ViewBuilder
	private var trailingMinimize: some View {
		if case let .returnToTab(_, minimize?, _) = leading {
			Button(action: minimize) {
				Image(systemName: "minus").font(.system(size: 13, weight: .semibold))
			}
			.buttonStyle(BrowserToolbarButtonStyle())
			.help(String.localized(.appUI.pagePicture.minimize))
			.accessibilityLabel(String.localized(.appUI.pagePicture.minimize))
			.accessibilityIdentifier("page-picture-minimize")
		}
	}

	/// Page PiP's Close at the header's trailing corner (DEV-1345). Its label says Close Tab, so
	/// it isn't taken for closing Picture in Picture alone.
	@ViewBuilder
	private var trailingClose: some View {
		if case let .returnToTab(_, _, close?) = leading {
			Button(action: close) {
				Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
			}
			.buttonStyle(BrowserToolbarButtonStyle())
			.help(BrowserCommand.closeTab.title)
			.accessibilityLabel(BrowserCommand.closeTab.title)
			.accessibilityIdentifier("page-picture-close-tab")
		}
	}

	@ViewBuilder
	private var historyButtons: some View {
		switch history {
		case let .back(onBack):
			if let onBack { historyButton(.back, action: onBack) }

		case let .backAndForward(onBack, onForward):
			if let onBack { historyButton(.back, action: onBack).transition(.opacity) }
			if let onForward { historyButton(.forward, action: onForward).transition(.opacity) }
		}
	}

	private enum Direction {
		case back
		case forward
	}

	private func historyButton(
		_ direction: Direction,
		action: (() -> Void)?
	) -> some View {
		let title = direction == .back
		? String.localized(.appUI.navigation.back)
		: String.localized(.appUI.navigation.forward)
		return Button { action?() } label: {
			Image(systemName: direction == .back ? "chevron.left" : "chevron.right")
				.font(.system(size: 13, weight: .semibold))
		}
		.buttonStyle(BrowserToolbarButtonStyle())
		.disabled(action == nil)
		.help(title)
		.accessibilityLabel(title)
	}
}

extension LittleWindowHeader where DragArea == LittleWindowDragArea {
	/// A header whose background drags the window as AppKit does, as Little Arx's.
	public init(
		leading: Leading,
		keepOnTop: LittleWindowKeepOnTop? = nil,
		url: URL?,
		isLoading: Bool,
		history: History,
		onActivate: (() -> Void)?,
		onCopy: @escaping () -> Void,
		readingMode: ReadingModeIndicator? = nil,
		translation: PageTranslationOfferSource? = nil,
		@ViewBuilder profilePicker: () -> ProfilePicker,
		@ViewBuilder accessory: () -> Accessory
	) {
		self.init(
			leading: leading,
			keepOnTop: keepOnTop,
			url: url,
			isLoading: isLoading,
			history: history,
			onActivate: onActivate,
			onCopy: onCopy,
			readingMode: readingMode,
			translation: translation,
			profilePicker: profilePicker,
			accessory: accessory,
			dragArea: { LittleWindowDragArea() }
		)
	}
}

/// Little Arx's Keep Window on Top pin: whether the window floats on top, and what switches it.
public struct LittleWindowKeepOnTop {
	public var isOn: Bool
	public var toggle: () -> Void

	public init(
		isOn: Bool,
		toggle: @escaping () -> Void
	) {
		self.isOn = isOn
		self.toggle = toggle
	}
}

/// Little Arx's pin (Max, 5 December): a field of the URL bar's height and surface, holding the
/// pin as the URL bar holds the profile picker. Pinned, the pin sits on the profile badge's pill;
/// unpinned, the field stays and the pill goes.
internal struct LittleWindowPinButton: View {
	internal let keepOnTop: LittleWindowKeepOnTop

	@SwiftUI.State
	private var hovered: Bool = false

	private static let height = BrowserMetrics.LittleArx.addressHeight
	private static let inset = BrowserMetrics.URLBar.accessoryInset
	private static let pillSize = BrowserMetrics.URLBar.accessoryHeight(forHeight: height)

	internal var body: some View {
		let title = String.localized(.appUI.menu.keepWindowOnTop)
		Button(action: keepOnTop.toggle) {
			Image(systemName: keepOnTop.isOn ? "pin.fill" : "pin.slash")
				.font(.system(size: 12, weight: .semibold))
				.contentTransition(.symbolEffect(.replace))
				.foregroundStyle(BrowserTheme.text.opacity(hovered ? 0.9 : 0.62))
				.frame(width: Self.pillSize, height: Self.pillSize)
				.background(pillFill, in: RoundedRectangle(
					cornerRadius: BrowserMetrics.URLBar.accessoryCornerRadius(forHeight: Self.height),
					style: .continuous
				))
				.padding(Self.inset)
				.modifier(SidebarControlSurface(
					fill: SidebarControlFill.tint(hovered: hovered),
					shape: RoundedRectangle(
						cornerRadius: BrowserMetrics.URLBar.cornerRadius(forHeight: Self.height),
						style: .continuous
					)
				))
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
		.animation(.easeOut(duration: 0.12), value: hovered)
		.animation(.easeOut(duration: 0.15), value: keepOnTop.isOn)
		.help(title)
		.accessibilityLabel(title)
		.accessibilityAddTraits(keepOnTop.isOn ? [.isToggle, .isSelected] : .isToggle)
		.accessibilityIdentifier("little-arx-keep-on-top")
	}

	/// The profile badge's pill while pinned; none while unpinned.
	private var pillFill: Color {
		keepOnTop.isOn ? .black.opacity(hovered ? 0.28 : 0.06) : .clear
	}
}

/// The header's background in Little Arx: a drag there moves the window.
public struct LittleWindowDragArea: View {
	public init() {}

	public var body: some View {
		Color.clear.contentShape(.rect).gesture(WindowDragGesture())
	}
}

/// Little Arx's profile picker (DEV-523), which Page PiP's header shares (DEV-1105): the page's
/// profile as a badge in the URL bar, opening a menu of profiles; choosing another reopens the
/// page in it. A profile the page can't move to is disabled.
public struct LittleWindowProfilePicker: View {
	public struct Option: Identifiable, Equatable, Sendable {
		public var id: Profile.ID
		public var name: String
		public var isEnabled: Bool

		public init(
			id: Profile.ID,
			name: String,
			isEnabled: Bool
		) {
			self.id = id
			self.name = name
			self.isEnabled = isEnabled
		}
	}

	private let options: [Option]
	private let currentID: Profile.ID?
	private let onSelect: (Profile.ID) -> Void

	public init(
		options: [Option],
		currentID: Profile.ID?,
		onSelect: @escaping (Profile.ID) -> Void
	) {
		self.options = options
		self.currentID = currentID
		self.onSelect = onSelect
	}

	public var body: some View {
		Menu {
			ForEach(options) { option in
				Button {
					onSelect(option.id)
				} label: {
					if option.id == currentID {
						Label(option.name, systemImage: "checkmark")
					} else {
						Text(option.name)
					}
				}
				.disabled(!option.isEnabled)
			}
		} label: {
			// The name while there's room for it, as Little Arx's, cut shorter as the room
			// narrows; the face alone in a narrow window, such as Page PiP's narrowest (DEV-1153).
			ViewThatFits(in: .horizontal) {
				badge(showsName: true)
					.frame(maxWidth: Self.maximumWidth)
					.fixedSize(horizontal: true, vertical: false)
				badge(showsName: true)
					.frame(maxWidth: Self.compactWidth)
					.fixedSize(horizontal: true, vertical: false)
				badge(showsName: false)
					.fixedSize(horizontal: true, vertical: false)
			}
		}
		.menuStyle(.button)
		.buttonStyle(.plain)
		.menuIndicator(.hidden)
		.fixedSize(horizontal: false, vertical: true)

		// The badge takes its room before the address, which cuts itself short first.
		.layoutPriority(1)
		.help(String.localized(.appUI.littleArx.profile))
		.accessibilityLabel(currentName)
	}

	/// The widest the badge gets; a longer name is cut short.
	internal static let maximumWidth: CGFloat = 140

	/// Where there isn't room for that, a long name is cut short at about a short one's width.
	internal static let compactWidth: CGFloat = 96

	private var currentName: String {
		options.first { $0.id == currentID }?.name ?? ""
	}

	private func badge(showsName: Bool) -> some View {
		ProfileBadge(
			name: currentName,
			showsName: showsName,
			height: BrowserMetrics.URLBar.accessoryHeight(forHeight: BrowserMetrics.LittleArx.addressHeight),
			cornerRadius: BrowserMetrics.URLBar.accessoryCornerRadius(forHeight: BrowserMetrics.LittleArx.addressHeight)
		)
	}
}

/// Page PiP's header (DEV-1105): Little Arx's, with Return to Tab for the window's buttons, Back
/// and Forward, Little Arx's profile picker, and no "Open in", since the page already has a place.
/// With `onActivate`, clicking the address edits it, as the main window's does (DEV-1124);
/// without, it only shows.
public struct PagePictureInPictureHeader<ProfilePicker: View, DragArea: View>: View {
	private let url: URL?
	private let isLoading: Bool
	private let onReturnToTab: () -> Void
	private let onMinimize: (() -> Void)?
	private let onCloseTab: (() -> Void)?
	private let onBack: (() -> Void)?
	private let onForward: (() -> Void)?
	private let onActivate: (() -> Void)?
	private let onCopy: () -> Void
	private let readingMode: ReadingModeIndicator?
	private let translation: PageTranslationOfferSource?
	private let profilePicker: ProfilePicker
	private let dragArea: DragArea

	/// - Parameters:
	///   - onMinimize: Closes the window and leaves the page in its tab, without showing the tab;
	///     `nil` shows no Minimize.
	///   - onCloseTab: Closes the window and its tab (DEV-1345); `nil` shows no Close.
	///   - onBack: `nil` while there's nowhere to go back to, which hides Back.
	///   - onForward: `nil` while there's nowhere to go forward to, which hides Forward.
	///   - onActivate: Edits the address, on a click on it; `nil` leaves it showing only.
	///   - readingMode: The page's reading mode, where the window can show the article.
	///   - translation: Translation Available and its popover.
	public init(
		url: URL?,
		isLoading: Bool,
		onReturnToTab: @escaping () -> Void,
		onMinimize: (() -> Void)? = nil,
		onCloseTab: (() -> Void)? = nil,
		onBack: (() -> Void)?,
		onForward: (() -> Void)?,
		onActivate: (() -> Void)? = nil,
		onCopy: @escaping () -> Void,
		readingMode: ReadingModeIndicator? = nil,
		translation: PageTranslationOfferSource? = nil,
		@ViewBuilder profilePicker: () -> ProfilePicker,
		@ViewBuilder dragArea: () -> DragArea
	) {
		self.url = url
		self.isLoading = isLoading
		self.onReturnToTab = onReturnToTab
		self.onMinimize = onMinimize
		self.onCloseTab = onCloseTab
		self.onBack = onBack
		self.onForward = onForward
		self.onActivate = onActivate
		self.onCopy = onCopy
		self.readingMode = readingMode
		self.translation = translation
		self.profilePicker = profilePicker()
		self.dragArea = dragArea()
	}

	public var body: some View {
		LittleWindowHeader(
			leading: .returnToTab(onReturnToTab, minimize: onMinimize, close: onCloseTab),
			url: url,
			isLoading: isLoading,
			history: .backAndForward(back: onBack, forward: onForward),
			onActivate: onActivate,
			onCopy: onCopy,
			readingMode: readingMode,
			translation: translation,
			profilePicker: { profilePicker },
			accessory: { EmptyView() },
			dragArea: { dragArea }
		)
	}
}
