import BrowserCore
import SwiftUI

/// BrowserSidebar only measures all the rows while a drag is under way.
/// At rest we mirror the spacing for its unpinned list using the same metrics.
internal struct TourPracticeSidebar: View {
	private typealias Tab = TourSample.Tab

	private let demo: TourDemo
	private let practice: TourPractice
	private let send: (TourPractice.Action) -> Void

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var scrollY: CGFloat = 0

	internal init(
		demo: TourDemo,
		practice: TourPractice,
		send: @escaping (TourPractice.Action) -> Void
	) {
		self.demo = demo
		self.practice = practice
		self.send = send
	}

	internal var body: some View {
		VStack(spacing: BrowserMetrics.Sidebar.sectionSpacing) {
			Color.clear.frame(height: 36)
			URLBar(
				url: practice.selected.flatMap { URL(string: "https://\($0.host)") },
				onActivate: open,
				onCopy: {}
			)

			let items: [SidebarItem] = rows
			BrowserSidebar(
				spaceName: String.localized(.appUI.onboarding.tour.sample.space),
				spaceSymbol: "briefcase",
				savedItems: [],
				unpinnedTabs: items,
				selectedID: practice.selected?.item.id,
				isNewTabPending: practice.selected == nil,
				canClearTabs: false,
				spaceMenu: AnyView(
					Button(String.localized(.appUI.onboarding.tour.practice.restore)) { send(.restore) }
				),
				showsPinnedHint: false,
				canRenameSpace: false,
				onAction: handle
			)
			.onScrollGeometryChange(for: CGFloat.self) { geometry in
				geometry.contentOffset.y + geometry.contentInsets.top
			} action: { _, offset in
				scrollY = offset
			}
			.overlayPreferenceValue(SidebarRowFrames.self) { frames in
				GeometryReader { area in
					if let frame = targetFrame(
						items,
						measured: frames,
						width: area.size.width
					) {
						Color.clear
							.frame(width: frame.width, height: frame.height)
							.tourTarget(true, radius: BrowserMetrics.Row.cornerRadius)
							.position(x: frame.midX, y: frame.midY)
					}
				}
				.clipped()
				.allowsHitTesting(false)
			}
			.padding(.horizontal, -BrowserMetrics.Sidebar.horizontalPadding)
			.environment(\.splitPaneLimits, SplitPaneLimits(horizontal: 2, vertical: 2))
			.environment(\.sidebarAcceptsDrops, demo == .splitView)
			.environment(\.sidebarRowMotion, !reduceMotion)
			.environment(\.browserPeekedTab, practice.peeking ? TourSample.peekedTab : nil)
		}
		.padding(.horizontal, BrowserMetrics.Sidebar.horizontalPadding + 2)
		.padding(.bottom, 6)
	}

	private var rows: [SidebarItem] {
		practice.tabs.compactMap { tab in
			guard let pair = practice.pair, pair.contains(tab) else { return item(tab) }
			guard tab == pair.left else { return nil }
			var row: SidebarItem = item(tab)
			row.split = .init(
				id: pair.left.split(with: pair.right).id,
				members: [item(pair.left), item(pair.right)]
			)
			return row
		}
	}

	private func open() {
		send(.newTab)
	}

	private func item(_ tab: Tab) -> SidebarItem {
		var row: SidebarItem = tab.item
		row.interactions = [.select, .trailingAction]
		if demo == .splitView { row.interactions.insert(.move) }
		return row
	}

	private func targetFrame(
		_ items: [SidebarItem],
		measured: [SidebarItem.ID: CGRect],
		width: CGFloat
	) -> CGRect? {
		guard
			practice.sidebar == .restored,
			practice.selected != .sidebarWidth,
			practice.activePair == nil
		else { return nil }
		let target: SidebarItem.ID = Tab.sidebarWidth.item.id
		guard let index = items.firstIndex(where: { $0.id == target || $0.split?.memberIDs.contains(target) == true })
		else { return nil }

		let origin: CGFloat = BrowserMetrics.Section.headerHeight + 4 - scrollY
		if let frame = measured[items[index].id], !frame.isEmpty {
			return frame.offsetBy(dx: 0, dy: origin)
		}

		let gap: CGFloat = BrowserMetrics.Row.spacing
		let height: CGFloat = BrowserMetrics.Row.height
		let inset: CGFloat = BrowserMetrics.Sidebar.horizontalPadding
		let padding: CGFloat = BrowserMetrics.Section.dividerSpacing - gap
		let divider: CGFloat = BrowserMetrics.Section.dividerRowHeight + 2 * padding + gap
		let top: CGFloat = divider + CGFloat(index + 1) * (height + gap)
		return CGRect(
			x: inset,
			y: origin + top,
			width: width - 2 * inset,
			height: height
		)
	}

	private func tab(_ id: SidebarItem.ID) -> Tab? {
		practice.tabs.first { $0.item.id == id }
	}

	private func move(
		_ id: SidebarItem.ID,
		to target: SidebarDropTarget
	) {
		// Only a pair of sample identifiers may produce a split.
		guard demo == .splitView, let moving = tab(id) else { return }
		switch target {
		case let .split(other):
			if let anchor = tab(other) { send(.drop(moving, onto: anchor)) }
		case let .before(other), let .after(other):
			if let anchor = tab(other) { send(.move(
				moving,
				beside: anchor,
				after: target == .after(other)
			)) }
		case .unpinnedRoot:
			if let last = practice.tabs.last { send(.move(
				moving,
				beside: last,
				after: true
			)) }
		default:
			break
		}
	}

	private func handle(_ action: SidebarAction) {
		switch action {
		case let .select(id), let .selectOnPress(id):
			if let page = tab(id) { send(.select(page)) }
		case let .close(id):
			if let page = tab(id) { send(.close(page)) }
		case let .closeTabs(ids), let .archiveTabs(ids):
			for id in ids {
				if let page = tab(id) { send(.close(page)) }
			}
		case let .move(id, target):
			move(id, to: target)
		case let .moveItems(ids, target):
			if ids.count == 1, let id = ids.first { move(id, to: target) }
		case let .splitGroup(.focus(_, id)):
			if let page = tab(.tab(id)) { send(.select(page)) }
		case .splitGroup(.separate), .splitGroup(.separateAll):
			send(.separate)
		case .newTab, .openCommandBar:
			open()
		default:
			break
		}
	}
}
