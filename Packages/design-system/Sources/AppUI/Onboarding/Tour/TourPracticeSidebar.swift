import BrowserCore
import SwiftUI

extension TourPractice.Pair {
	fileprivate var id: UUID { left.split(with: right).id }
}

extension TourPractice {
	internal enum GuideStep {
		case hide
		case show
		case choose
		case peek
		case openSplit
		case separate
		case done
	}

	internal var guideStep: GuideStep {
		if sidebarHidden { return .show }
		if sidebar == .visible { return .hide }
		if peeking { return .openSplit }
		if completed { return .done }
		if activePair != nil { return .separate }
		if !switched || selected != .sidebarWidth { return .choose }
		return .peek
	}

	internal var canReopen: Bool { !closed.isEmpty }
	internal var sidebarHidden: Bool { sidebar == .hidden }
	internal var leftFocused: Bool {
		guard let activePair else { return false }
		return selected == activePair.left
	}

	internal var instruction: (title: String, detail: String) {
		let title = Tab.sidebarWidth.item.title
		switch guideStep {
		case .hide:
			return (String.localized(.appUI.onboarding.tour.practice.sidebarTitle), String.localized(.appUI.onboarding.tour.practice.hide))
		case .show:
			return (String.localized(.appUI.onboarding.tour.tabs.revealedTitle), String.localized(.appUI.onboarding.tour.tabs.reveal))
		case .choose:
			if !tabs.contains(.sidebarWidth) {
				return (String.localized(.appUI.onboarding.tour.tabs.reopenTitle), String.localized(.appUI.onboarding.tour.tabs.reopenDetail(title)))
			}
			return (String.localized(.appUI.onboarding.tour.tabs.switchTitle), String.localized(.appUI.onboarding.tour.tabs.switchDetail(title)))
		case .peek:
			return didPeek
			? (String.localized(.appUI.onboarding.tour.tabs.splitTitle), String.localized(.appUI.onboarding.tour.tabs.again))
			: (String.localized(.appUI.onboarding.tour.tabs.peekTitle), String.localized(.appUI.onboarding.tour.practice.link))
		case .openSplit:
			return (String.localized(.appUI.onboarding.tour.tabs.bothTitle), String.localized(.appUI.onboarding.tour.tabs.bothDetail))
		case .separate:
			return (String.localized(.appUI.onboarding.tour.tabs.separateTitle), String.localized(.appUI.onboarding.tour.tabs.separateDetail))
		case .done:
			return activePair == nil
			? (String.localized(.appUI.onboarding.tour.tabs.pairTitle), String.localized(.appUI.onboarding.tour.tabs.pairDetail))
			: (String.localized(.appUI.onboarding.tour.tabs.doneTitle), String.localized(.appUI.onboarding.tour.tabs.doneDetail))
		}
	}

	fileprivate var rows: [SidebarItem] {
		tabs.compactMap { tab in
			guard let pair, pair.contains(tab) else { return item(tab) }
			guard tab == pair.left else { return nil }
			var row = item(tab)
			row.isPinned = pinned && pair.contains(.sidebarWidth)
			row.split = SidebarItem.Split(id: pair.id, members: [item(pair.left), item(pair.right)])
			return row
		}
	}

	private func item(_ tab: Tab) -> SidebarItem {
		var item = tab.item
		item.isPinned = pinned && tab == .sidebarWidth
		item.interactions = [.select, .trailingAction, .move]
		return item
	}

	fileprivate func tab(_ id: SidebarItem.ID) -> Tab? {
		tabs.first { $0.item.id == id }
	}
}

internal struct TourPracticeSidebar: View {
	private let tabs: TourPractice
	private let motion: Bool
	private let send: (TourPractice.Action) -> Void

	@SwiftUI.State
	private var scrollY: CGFloat = 0

	internal init(
		tabs: TourPractice,
		motion: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.tabs = tabs
		self.motion = motion
		self.send = send
	}

	internal var body: some View {
		VStack(spacing: BrowserMetrics.Sidebar.sectionSpacing) {
			// The toolbar lives above the sliding sidebar so its toggle never vanishes.
			Color.clear.frame(height: 27).padding(.top, 9)
			URLBar(
				url: tabs.selected.flatMap { URL(string: "https://\($0.host)") },
				onActivate: { action(.newTab) },
				onCopy: { OnboardingSounds.shared.play(.valid) }
			)
			let rows = tabs.rows
			BrowserSidebar(
				spaceName: String.localized(.appUI.onboarding.tour.tabs.studio),
				spaceSymbol: "briefcase",
				savedItems: rows.filter(\.isPinned),
				unpinnedTabs: rows.filter { !$0.isPinned },
				selectedID: tabs.selected?.item.id,
				isNewTabPending: tabs.selected == nil,
				canClearTabs: false,
				spaceMenu: AnyView(Button(String.localized(.appUI.onboarding.tour.tabs.restore)) {
					send(.restore)
				}),
				showsPinnedHint: false,
				canRenameSpace: false,
				onAction: action
			)
			.onScrollGeometryChange(for: CGFloat.self) { geometry in
				geometry.contentOffset.y + geometry.contentInsets.top
			} action: { _, offset in
				scrollY = offset
			}
			.overlayPreferenceValue(SidebarRowFrames.self) { frames in
				GeometryReader { area in
					if let frame = targetFrame(
						rows,
						measured: frames,
						width: area.size.width
					) {
						GuideTarget(motion: motion, radius: BrowserMetrics.Row.cornerRadius)
							.frame(width: frame.width, height: frame.height)
							.position(x: frame.midX, y: frame.midY)
					}
				}
				.allowsHitTesting(false)
			}
			.padding(.horizontal, -BrowserMetrics.Sidebar.horizontalPadding)
			.environment(\.splitPaneLimits, SplitPaneLimits(horizontal: 2, vertical: 2))
			.environment(\.sidebarAcceptsDrops, !tabs.sidebarHidden)
			.environment(\.sidebarRowMotion, motion)
			.environment(\.browserPeekedTab, tabs.peeking ? TourSample.peekedTab : nil)
		}
		.padding(.horizontal, BrowserMetrics.Sidebar.horizontalPadding + 2)
		.padding(.bottom, 6)
		.focusEffectDisabled()
	}

	/// A drop from another app or another window cannot introduce a new tab.
	private func move(
		_ ids: [SidebarItem.ID],
		to target: SidebarDropTarget
	) {
		let moving = ids.compactMap(tabs.tab)
		guard !moving.isEmpty, moving.count == ids.count else { return }

		switch target {
		case let .split(id):
			guard
				moving.count == 1,
				let left = tabs.tab(id),
				let right = moving.first
			else { return }
			send(.drop(right, onto: left))

		case let .before(id), let .after(id):
			guard let anchor = tabs.tab(id) else { return }
			send(.move(
				moving,
				beside: anchor,
				after: target == .after(id)
			))

		case .savedRoot:
			if moving == [.sidebarWidth] { send(.pinTab(true)) }

		case .unpinnedRoot:
			send(.move(
				moving,
				beside: nil,
				after: true
			))

		default:
			break
		}
	}

	private func action(_ action: SidebarAction) {
		switch action {
		case let .select(id), let .selectOnPress(id):
			if let page = tabs.tab(id) { send(.select(page)) }

		case let .removePin(id):
			if tabs.tab(id) == .sidebarWidth { send(.pinTab(false)) }

		case let .reset(id):
			if tabs.pinned && tabs.tab(id) == .sidebarWidth { send(.select(.sidebarWidth)) }

		case let .close(id):
			if let page = tabs.tab(id) { send(.close(page)) }

		case let .closeTabs(ids), let .archiveTabs(ids):
			for page in ids.compactMap(tabs.tab) { send(.close(page)) }

		case let .closeOtherTabs(id):
			if let kept = tabs.tab(id) {
				for page in tabs.tabs where page != kept { send(.close(page)) }
			}

		case let .closeTabsBelow(id):
			if let index = tabs.tabs.firstIndex(where: { $0.item.id == id }) {
				for page in tabs.tabs.dropFirst(index + 1) { send(.close(page)) }
			}

		case let .move(id, target):
			move([id], to: target)

		case let .moveItems(ids, target):
			move(ids, to: target)

		case let .splitGroup(.focus(group, id)):
			if tabs.pair?.id == group, let page = tabs.tab(.tab(id)) { send(.select(page)) }

		case .splitGroup(.separate), .splitGroup(.separateAll):
			send(.separate)

		case .newTab, .openCommandBar:
			send(.newTab)

		default:
			break
		}
	}

	// BrowserSidebar emits list-space row bounds during a drag. At rest it
	// measures only the selected tab, so mirror its layout for the next tab.
	private func targetFrame(
		_ rows: [SidebarItem],
		measured: [SidebarItem.ID: CGRect],
		width: CGFloat
	) -> CGRect? {
		guard tabs.guideStep == .choose else { return nil }
		let target = TourPractice.Tab.sidebarWidth.item.id
		guard let index = rows.firstIndex(where: { $0.id == target || $0.split?.memberIDs.contains(target) == true })
		else { return nil }
		let row = rows[index]
		let origin = BrowserMetrics.Section.headerHeight + 4 - scrollY
		if let frame = measured[row.id], !frame.isEmpty {
			return frame.offsetBy(dx: 0, dy: origin)
		}
		let gap = BrowserMetrics.Row.spacing
		let height = BrowserMetrics.Row.height
		let inset = BrowserMetrics.Sidebar.horizontalPadding

		// The divider has its own vertical padding on both edges, then a
		// normal row gap. New Tab occupies the first open row.
		let padding = BrowserMetrics.Section.dividerSpacing - gap
		let divider = BrowserMetrics.Section.dividerRowHeight + 2 * padding + gap
		let top = row.isPinned ? 0 : divider + CGFloat(index + 1) * (height + gap)
		return CGRect(
			x: inset,
			y: origin + top,
			width: width - 2 * inset,
			height: height
		)
	}
}

internal struct TabGuideToolbar: View {
	private let tabs: TourPractice
	private let motion: Bool
	private let send: (TourPractice.Action) -> Void

	internal init(
		tabs: TourPractice,
		motion: Bool,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.tabs = tabs
		self.motion = motion
		self.send = send
	}

	internal var body: some View {
		HStack(spacing: 8) {
			SampleWindowButtons()
				.frame(width: BrowserMetrics.Toolbar.windowControlsWidth, height: 16)
				.allowsHitTesting(false)
				.accessibilityHidden(true)
			Button { send(.toggleSidebar) } label: { Image(systemName: "sidebar.left") }
				.keyboardShortcut(KeyboardShortcut("s", modifiers: .command))
				.accessibilityLabel(
					tabs.sidebarHidden ? String.localized(.appUI.onboarding.tour.tabs.show) : String.localized(.appUI.onboarding.tour.tabs.hide)
				)
				.help(
					tabs.sidebarHidden ? String.localized(.appUI.onboarding.tour.tabs.showHelp) : String.localized(.appUI.onboarding.tour.tabs.hideHelp)
				)
				.overlay {
					if tabs.guideStep == .hide || tabs.guideStep == .show {
						GuideTarget(motion: motion, radius: BrowserMetrics.Toolbar.buttonCornerRadius)
					}
				}
			Spacer(minLength: 0)
			if !tabs.sidebarHidden && tabs.canReopen {
				Button { send(.reopen) } label: { Image(systemName: "arrow.uturn.backward") }
					.keyboardShortcut(KeyboardShortcut("t", modifiers: [.shift, .command]))
					.accessibilityLabel(String.localized(.appUI.onboarding.tour.tabs.reopen))
					.help(String.localized(.appUI.onboarding.tour.tabs.reopenHelp))
			}
		}
		.font(.system(size: BrowserMetrics.Toolbar.symbolSize, weight: .regular))
		.foregroundStyle(BrowserTheme.text)
		.buttonStyle(BrowserToolbarButtonStyle())
		.focusEffectDisabled()
		.padding(.leading, BrowserMetrics.Sidebar.horizontalPadding + 9)
		.padding(.trailing, BrowserMetrics.Sidebar.horizontalPadding + 2)
		.frame(height: 27)
		.padding(.top, 9)
	}
}
