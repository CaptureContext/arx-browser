import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import SidebarFeature
import SwiftUI
import _ComposableArchitecture

/// Gets the page a press or a swipe says is about to be shown drawing ahead of time, so
/// selecting it shows its last frame at once instead of an empty card.
///
/// A hover alone stages nothing (DEV-941). A staged page is in the window, so Chromium treats
/// it as shown: it unfreezes, runs its timers at full rate and moves to the front of the
/// recently used tabs that are protected from freezing. Staging a hovered page let a pointer
/// sweep down the sidebar wake every page it crossed. A sidebar row selects its tab when the
/// click ends, so a left mouse down on the hovered row stages its page instead, which gives
/// the page the length of the press to draw before the click shows it.
///
/// It works outside SwiftUI: a press or a swipe frame changes nothing the window renders.
/// While the sidebar settles on a space after a swipe, it shows that space's page, which the
/// window selects only once the sidebar lands, until the page card takes it.
@MainActor
internal final class MainPageStaging {
	internal let controller: BrowserSurfaceStageController

	/// One stage per pane of a Split View coming in (DEV-1529), laid out by `splitStage`.
	internal let paneControllers: [BrowserSurfaceStageController]

	/// Where the panes' stages are, over the page card.
	internal weak var splitStage: MainSplitStageView? {
		didSet { splitStage?.split = incomingSplit }
	}

	/// The Split View whose panes are staged now, if any.
	internal private(set) var incomingSplit: MainIncomingSplit?

	private let store: StoreOf<MainFeature>

	/// The sidebar tab under the pointer. Nothing is staged for it until it's pressed.
	private var hoveredTabID: BrowserCore.Tab.ID?

	/// The hovered tab a left mouse down landed on, whose page is staged for the click.
	private var pressedTabID: BrowserCore.Tab.ID?

	/// Watches for that mouse down only while a tab is hovered.
	private var pressMonitor: Any?

	/// The space a swipe is uncovering, or settling on.
	private var revealedSpaceID: Space.ID?

	/// Whether the sidebar is settling on `revealedSpaceID`, which is selected as it lands.
	private var isLanding: Bool

	internal init(
		store: StoreOf<MainFeature>,
		surface: BrowserSurfaceClient,
		waitsForFrame: Bool = BrowserPageSwap.isEnabled
	) {
		self.store = store
		self.controller = .init(client: surface, waitsForFrame: waitsForFrame)
		self.paneControllers = (0..<MainIncomingSplit.maximumPanes).map { _ in
			.init(client: surface, waitsForFrame: waitsForFrame)
		}
		self.incomingSplit = nil
		self.hoveredTabID = nil
		self.pressedTabID = nil
		self.pressMonitor = nil
		self.revealedSpaceID = nil
		self.isLanding = false
	}

	isolated deinit {
		if let pressMonitor { NSEvent.removeMonitor(pressMonitor) }
	}

	internal func hover(_ id: UUID?) {
		let hovered = id.map(BrowserCore.Tab.ID.init(rawValue:))
		guard hovered != hoveredTabID else { return }

		hoveredTabID = hovered
		updatePressMonitor()
		guard pressedTabID != nil else { return }

		pressedTabID = nil
		update()
	}

	/// A left mouse down on the hovered tab's row: its click is about to show it.
	internal func pressHoveredTab() {
		guard let hoveredTabID, pressedTabID != hoveredTabID else { return }

		pressedTabID = hoveredTabID
		update()
	}

	private func updatePressMonitor() {
		if hoveredTabID == nil {
			if let pressMonitor { NSEvent.removeMonitor(pressMonitor) }
			pressMonitor = nil
			return
		}
		guard pressMonitor == nil else { return }

		pressMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in

			// Shift, Command and Control clicks select for moving or open a menu, not the tab.
			guard
				let self,
				let window = event.window,
				window === self.controller.window,
				event.modifierFlags.isDisjoint(with: [.shift, .command, .control])
			else { return event }

			self.pressHoveredTab()
			return event
		}
	}

	internal func reveal(
		_ id: UUID?,
		isLanding: Bool
	) {
		let spaceID = id.map(Space.ID.init(rawValue:))
		guard revealedSpaceID != spaceID || self.isLanding != isLanding else { return }
		revealedSpaceID = spaceID
		self.isLanding = isLanding
		update()
	}

	/// A space selected some other way than the landing ends it, so its page isn't shown later.
	internal func spaceSelected(_ id: Space.ID) {
		guard isLanding, let revealedSpaceID, revealedSpaceID != id else { return }
		self.revealedSpaceID = nil
		isLanding = false
		update()
	}

	private func update() {
		let shown = store.viewer.item.tab?.id
		// What the space shows once selected from this one: a Favorite selected here stays, so
		// its own page is already shown and nothing is staged (3 Dec 2026).
		let organization = store.sidebar.organization
		var revealed = revealedSpaceID.flatMap {
			organization.selectedTab(switchingFrom: store.sidebar.spaceID, to: $0)
		}

		// The page card has taken the landed page, so the landing is over.
		if isLanding, revealed == shown {
			revealedSpaceID = nil
			isLanding = false
			revealed = nil
		}
		let revealedSplit: SplitGroup? = revealedSpaceID.flatMap { organization.splitShown(selecting: revealed, in: $0) }
		let staged = Self.stagedTab(
			isSplit: store.viewer.isSplit,
			revealed: revealed,
			revealedShowsSplit: revealedSplit != nil,
			isLanding: isLanding,
			pressed: pressedTabID,
			shown: shown
		)
		let split: MainIncomingSplit? = Self.stagedSplit(
			revealedSplit,
			revealed: revealed,
			shown: shown,
			headers: .init(showsDeveloperHeaders: store.showsDeveloperHeader, isSplit: true),
			url: { organization.tabs[id: $0]?.restoration.url }
		)

		// The one-page stage lets go first, so a page it held is free for a pane's stage.
		controller.stage(staged.id, isPresented: staged.isPresented)
		stagePanes(split)
	}

	/// Each pane of the Split View coming in on a stage of its own, at its pane's page, before its
	/// page is staged there, so it comes into the window at the size its host gives it.
	private func stagePanes(_ split: MainIncomingSplit?) {
		incomingSplit = split
		if let splitStage {
			splitStage.split = split
			splitStage.layoutSubtreeIfNeeded()
		}
		for (index, pane) in paneControllers.enumerated() {
			pane.stage(split?.tabIDs[safe: index], isPresented: false)
		}
	}

	/// The Split View a landing or a swipe is bringing in, whose panes' pages are staged: not
	/// once the window shows it, nor while it shows the one-page stage's tab alone (DEV-1529).
	internal static func stagedSplit(
		_ group: SplitGroup?,
		revealed: BrowserCore.Tab.ID?,
		shown: BrowserCore.Tab.ID?,
		headers: BrowserPeekPaneHeaders = .init(showsDeveloperHeaders: false, isSplit: true),
		url: (BrowserCore.Tab.ID) -> URL? = { _ in nil }
	) -> MainIncomingSplit? {
		guard let group, let revealed, revealed != shown, group.tabIDs.contains(revealed) else { return nil }
		if let shown, group.tabIDs.contains(shown) { return nil }
		return .init(group: group, headers: headers, url: url)
	}

	/// The page to keep drawing on the stage, and whether the stage shows it over the page card.
	///
	/// Only a landing space's page that the card hasn't taken yet is shown. A pressed tab never
	/// is: the page it stages leaves the stage a moment after the hover ends, so showing the
	/// stage then would show that page over the card (DEV-787). Nor is a landing space's page
	/// that's one pane of the Split View the space shows (`revealedShowsSplit`): over the card, alone,
	/// it showed as one tab until the split took its place (DEV-1537). Its panes are staged on
	/// stages of their own instead (`stagedSplit`, DEV-1529), so it isn't staged here.
	internal static func stagedTab(
		isSplit: Bool,
		revealed: BrowserCore.Tab.ID?,
		revealedShowsSplit: Bool = false,
		isLanding: Bool,
		pressed: BrowserCore.Tab.ID?,
		shown: BrowserCore.Tab.ID?
	) -> (id: BrowserCore.Tab.ID?, isPresented: Bool) {
		guard !isSplit else { return (nil, false) }
		if let revealed, revealed != shown, !revealedShowsSplit {
			// Held until the page card has taken it.
			if isLanding { return (revealed, true) }
			return (revealed, false)
		}
		guard let pressed, pressed != shown else { return (nil, false) }
		return (pressed, false)
	}
}

extension Array {
	fileprivate subscript(safe index: Int) -> Element? {
		indices.contains(index) ? self[index] : nil
	}
}

/// The stage over the page card, with the card's corners and border while it shows a page.
internal struct MainPageStage: View {
	private let staging: MainPageStaging

	internal init(staging: MainPageStaging) {
		self.staging = staging
	}

	internal var body: some View {
		let shape = RoundedRectangle(cornerRadius: BrowserMetrics.PageCard.cornerRadius, style: .continuous)
		BrowserSurfaceStage(controller: staging.controller)
			// The page coming in moves from past the card's place (DEV-1433).
			.clipShapeFreeWhilePageAreaMoves(shape)
			.accessibilityHidden(true)
			.allowsHitTesting(false)
	}
}
