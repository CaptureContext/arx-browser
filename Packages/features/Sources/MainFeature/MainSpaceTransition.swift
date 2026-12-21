import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import QuartzCore
import SidebarFeature
import SwiftUI
import _ComposableArchitecture

/// Moves a window's page area with its sidebar when the space changes (DEV-1433), in the style
/// Settings › Appearance › Space transition chooses: Scroll, Lightweight or Magnetic. Instant
/// never makes one.
///
/// The sidebar's track drives it (`SidebarPageTransition`), so the fingers, a key and the
/// switcher's buttons move the page area on the same frames as the sidebar: under the fingers a
/// transform for each gesture event, with implicit animations off, and a landing handed to the
/// render server as one animation.
///
/// The real pages move. Each page's own view, the host of each pane the window shows
/// (`BrowserSurfacePages`) and the stage holding the page of the space coming in
/// (`MainPageStaging`), takes the transition's transform on its layer, about the page card's
/// centre: never a new frame, and never out of the window and back, which would hide the page and
/// show it again. The page coming in is the live staged page, in the window before the transition
/// starts and still not the active tab until it lands; at rest it's in place, so nothing is
/// swapped for it. The page card's SwiftUI parts hide meanwhile and its clips let go
/// (`BrowserPageAreaMotion`), and each page travels as a card of its own instead: clipped to the
/// card's rounded corners, on the card's ground, with the card's hairline drawn opaque, so two
/// cards side by side never show each other's edge through theirs (3 Dec 2026). A Peek follows the
/// page area of the tab that opened it from the same motion. An empty page, which no page view
/// draws, is a card of the transition's own, moved the same way. No click, scroll or plain key
/// reaches a page while the page area moves.
@MainActor
@Observable
internal final class MainSpaceTransition {
	/// What the sidebar's track moves. Handed to the pager only while a style other than Instant
	/// is on.
	@ObservationIgnored
	internal let pageTransition: SidebarPageTransition

	/// Whether page areas are moving, or standing in for the page coming in until the hand-off.
	internal private(set) var isActive: Bool

	@ObservationIgnored
	internal var style: SpaceTransitionStyle

	/// The window's page area motion, from its Peek host: what the page card's SwiftUI parts and
	/// the Peek read.
	@ObservationIgnored
	internal var pageAreaMotion: BrowserPageAreaMotion?

	@ObservationIgnored
	internal weak var view: MainSpaceTransitionView? {
		didSet { if view == nil { finish() } }
	}

	@ObservationIgnored
	private let store: StoreOf<MainFeature>

	@ObservationIgnored
	private let surface: BrowserSurfaceClient

	@ObservationIgnored
	private let stage: BrowserSurfaceStageController

	/// The stages of a Split View's panes coming in, in the group's order (DEV-1529).
	@ObservationIgnored
	private let paneStages: [BrowserSurfaceStageController]

	/// The transition being drawn, between these two spaces.
	@ObservationIgnored
	private var spaces: (from: UUID, to: UUID)?

	/// A transition that started after the window had already selected where it's going, as a
	/// tab chosen in another space does: the page leaving is gone, so nothing is drawn.
	@ObservationIgnored
	private var isSkipping: Bool

	/// Whether the stage's page is moving in as the page coming in.
	@ObservationIgnored
	private var hasIncomingPage: Bool

	/// Watches the stage for the page coming in, until the transition lands.
	@ObservationIgnored
	private var watch: Task<Void, Never>?

	/// Waits, at rest, for the window to show the space and its page.
	@ObservationIgnored
	private var handOffWait: Task<Void, Never>?

	@ObservationIgnored
	private var signpost: InteractionSignposts.SpaceTransition?

	/// The track has come to rest on the space coming in, which the window selects next.
	@ObservationIgnored
	private var hasLanded: Bool

	/// How long the window may take to select the space after landing.
	private static let longestHandOff: Duration = .seconds(1)

	/// Takes pictures of the pages, from the app (DEV-1529).
	@ObservationIgnored
	internal var pagePictures: BrowserPagePictures?

	/// The panes of the spaces this window's transitions left, pictured (DEV-1529).
	@ObservationIgnored
	internal private(set) var panePictures: MainPanePictureCache = .init()

	internal init(
		store: StoreOf<MainFeature>,
		surface: BrowserSurfaceClient,
		stage: BrowserSurfaceStageController,
		paneStages: [BrowserSurfaceStageController] = []
	) {
		self.pageTransition = .init()
		self.isActive = false
		self.style = .instant
		self.store = store
		self.surface = surface
		self.stage = stage
		self.paneStages = paneStages
		self.isSkipping = false
		self.hasIncomingPage = false
		self.hasLanded = false
		pageTransition.renderer = self
	}

	isolated deinit {
		watch?.cancel()
		handOffWait?.cancel()
	}

	/// The style went to Instant, or Reduce Motion came on: everything goes back at once.
	internal func cancel() {
		guard spaces != nil || isActive || isSkipping else { return }
		finish()
	}

	/// The window selected a space, which ends a landing that waits for it: the pages that left go
	/// back to their places in this same update, as the window's hosts take the page coming in.
	internal func spaceSelected() {
		guard let spaces, hasLanded, store.sidebar.spaceID.rawValue == spaces.to else { return }
		handOver()
		handOff()
	}

	/// The pages that left, kept off to the side since the landing, go back to their places, and
	/// the page card's own parts show again, in the update that selects the space: putting them
	/// back as the track came to rest, a turn before the selection, showed the page leaving in its
	/// place for a frame wherever the stage didn't cover it (3 Dec 2026).
	private func handOver() {
		view?.handOver()
		pageAreaMotion?.hidesPlace = false
		if pageAreaMotion?.isMoving == true { pageAreaMotion?.isMoving = false }
	}

	// MARK: - Steps

	private func begin(
		from: UUID,
		to: UUID
	) -> Bool {
		if isSkipping { return false }
		guard style != .instant, let view, view.window != nil else { return false }

		// The page area coming in would show the tab the window shows, as a Favorite does in a
		// space of its profile: only the sidebar moves (3 Dec 2026, Max: "no need to animate it at
		// all (since it's effectively the same tab)"). Nothing is moved or staged.
		if showsSameTab(from: from, to: to) {
			if spaces != nil { finish() }
			return false
		}
		if let spaces, spaces.from == from {
			hasLanded = false
			handOffWait?.cancel()
			if spaces.to != to {
				self.spaces = (from, to)
				hasIncomingPage = false
				stage.isShownForTransition = false
				for pane in paneStages { pane.isShownForTransition = false }
				for pane in [stage] + paneStages { pane.recession = nil }
				view.retarget(
					incomingContent: content(of: to),
					incomingAppearance: appearance(of: to),
					incomingPictures: incomingPictures(for: to),
					incomingTabs: tabsShown(by: to),
					recedingTabs: recedingTabs(at: to)
				)
				pageAreaMotion?.arrival = arrival(at: to)
				takeIncoming()
				watchIncoming()
			}
			return true
		}

		// Already gone where it's going: the page leaving has left the window.
		guard store.sidebar.spaceID.rawValue == from else {
			isSkipping = true
			return false
		}

		// One that hadn't handed off yet ends here, as the next one sets out from where it rests.
		if let signpost { InteractionSignposts.spaceTransitionEnded(signpost) }
		#if DEBUG
		if self.spaces != nil { MainSpaceTransitionProbe.update { $0.ended = true } }
		#endif
		watch?.cancel()
		handOffWait?.cancel()
		view.restore()
		for pane in [stage] + paneStages { pane.recession = nil }
		spaces = (from, to)
		hasLanded = false
		hasIncomingPage = false
		stage.isShownForTransition = false
		stage.isHeldForTransition = true
		for pane in paneStages {
			pane.isShownForTransition = false
			pane.isHeldForTransition = true
		}
		signpost = InteractionSignposts.spaceTransitionBegan(style.rawValue)
		view.begin(
			stage: stage.stageView,
			pages: Set(store.viewer.panes.compactMap(\.item.tab?.id)),
			outgoingContent: .of(
				selectedTab: store.viewer.item.tab?.id,
				isSplit: store.viewer.isSplit,
				placeholds: placeholds
			),
			incomingContent: content(of: to),
			incomingAppearance: appearance(of: to),

			// Still moving from a transition that hadn't handed off, the card's parts are hidden
			// already, and no update comes to say so.
			isRevealed: pageAreaMotion.map(\.isMoving) ?? isActive,
			paneOrder: store.viewer.panes.compactMap(\.item.tab?.id),
			headerHeights: headerHeights(),
			incomingPictures: incomingPictures(for: to),
			incomingTabs: tabsShown(by: to),
			recedingTabs: recedingTabs(at: to)
		)
		keepPictures(view.outgoingPictures, of: from)
		#if DEBUG
		MainSpaceTransitionProbe.began(style: style, from: from, to: to, cardSize: view.cardFrame.size, pages: view.outgoingFrames)
		MainSpaceTransitionProbe.update { $0.outgoingLayers = view.outgoingLayerCount }
		#endif
		if let pageAreaMotion {
			pageAreaMotion.hidesPlace = view.incomingDrawsGround && !store.viewer.isSplit
			pageAreaMotion.cardFrame = view.cardFromTop
			pageAreaMotion.arrival = arrival(at: to)
			if !pageAreaMotion.isMoving { pageAreaMotion.isMoving = true }
		}
		takeIncomingLayers()
		takeIncoming()
		if !isActive { isActive = true }
		watchIncoming()
		return true
	}

	/// How tall the header over each pane's page is now: the developer header over a local page,
	/// else a Split View pane's row, else none.
	private func headerHeights() -> [BrowserCore.Tab.ID: CGFloat] {
		let headers = BrowserPeekPaneHeaders(showsDeveloperHeaders: store.showsDeveloperHeader, isSplit: store.viewer.isSplit)
		var heights: [BrowserCore.Tab.ID: CGFloat] = [:]
		for pane in store.viewer.panes {
			guard let tab = pane.item.tab?.id else { continue }
			heights[tab] = headers.height(over: pane.item.navigation.url)
		}
		return heights
	}

	/// Keeps the panes of `space`, pictured as the transition set out, for coming back to it, and
	/// has the engine picture each page for them (DEV-1529).
	private func keepPictures(
		_ pictures: [MainPanePicture],
		of space: UUID
	) {
		panePictures.keep(pictures, for: space)
		guard let pagePictures, !pictures.isEmpty else { return }
		let scale: CGFloat = view?.window?.backingScaleFactor ?? 2
		for picture in pictures {
			let width = Int((picture.frame.width * scale).rounded())
			let tab = picture.tabID
			Task { @MainActor [weak self] in
				let image = await pagePictures.picture(tab.rawValue, width)
				self?.panePictures.setPage(image, of: tab, in: space)
			}
		}
	}

	/// The pictures of the panes `space` shows as it comes in, from when it was last left: only
	/// for the same tabs in the same panes (DEV-1529).
	private func incomingPictures(for space: UUID) -> [MainPanePicture] {
		let tabs = tabsShown(by: space)
		let pictures = MainPanePicture.matching(panePictures[space], tabs: tabs)
		return pictures.isEmpty ? hiddenPagePictures(of: tabs) : pictures
	}

	/// The tabs `space` shows once the window selects it: its Split View's, in its panes' order, or
	/// the one it selects.
	private func tabsShown(by space: UUID) -> [BrowserCore.Tab.ID] {
		let tab = selectedTab(of: space)
		guard let split = store.sidebar.organization.splitShown(selecting: tab, in: .init(rawValue: space)) else {
			return tab.map { [$0] } ?? []
		}
		return Array(split.tabIDs.prefix(MainIncomingSplit.maximumPanes))
	}

	/// The tabs of `space` whose panes come in behind a Peek parked over them (DEV-1536), known
	/// before the Peeks are drawn, so their panes are receded from the first frame.
	private func recedingTabs(at space: UUID) -> Set<BrowserCore.Tab.ID> {
		guard let recedes = pageAreaMotion?.recedingTabs else { return [] }
		let arrival = BrowserPageAreaArrival(
			spaceID: space,
			tabID: selectedTab(of: space)?.rawValue,
			panes: tabsShown(by: space).map { .init(tabID: $0.rawValue, frame: .zero) }
		)
		return Set(recedes(arrival).map(BrowserCore.Tab.ID.init(rawValue:)))
	}

	/// How a pane's stage draws its page while the space comes in: as a page behind a Peek does,
	/// when one comes in over it.
	private func recession(of tab: BrowserCore.Tab.ID) -> BrowserSurfaceRecession? {
		guard view?.recedingPane(of: tab) != nil else { return nil }
		return .init(opacity: BrowserMetrics.Peek.backgroundOpacity, blurRadius: BrowserMetrics.Peek.backgroundBlurRadius)
	}

	/// The panes of a space this window left without a transition, or long ago, from the pictures
	/// their pages left when they were hidden (DEV-1539): the pages only, at half their size, which
	/// decodes within a frame. None unless every page has one. Their frames are the card's to set.
	private func hiddenPagePictures(of tabs: [BrowserCore.Tab.ID]) -> [MainPanePicture] {
		guard let snapshots = surface.snapshots else { return [] }
		let headers = BrowserPeekPaneHeaders(showsDeveloperHeaders: store.showsDeveloperHeader, isSplit: tabs.count > 1)
		let pictures = tabs.compactMap { tab -> MainPanePicture? in
			guard let page = snapshots.snapshot(of: tab)?.image(subsampling: 2) else { return nil }
			let url = store.sidebar.organization.tabs[id: tab]?.restoration.url
			return .init(tabID: tab, frame: .zero, headerHeight: headers.height(over: url), page: page)
		}
		return pictures.count == tabs.count ? pictures : []
	}

	/// The space coming in and the tab it shows, which the Peek parked over that tab comes in with
	/// (DEV-1517).
	private func arrival(at space: UUID) -> BrowserPageAreaArrival {
		let tab = selectedTab(of: space)
		let split = store.sidebar.organization.splitShown(selecting: tab, in: .init(rawValue: space))
		return Self.arrival(at: space, tab: tab, split: split, card: view?.cardFromTop)
	}

	/// The space coming in, the tab it shows and, for a Split View, each pane's tab over its pane's
	/// card in `card`, the page card from the window content's top-left (DEV-1529): a Peek parked
	/// over any of them comes in over its own pane.
	internal static func arrival(
		at space: UUID,
		tab: BrowserCore.Tab.ID?,
		split: SplitGroup?,
		card: CGRect?
	) -> BrowserPageAreaArrival {
		guard let split, let card else { return .init(spaceID: space, tabID: tab?.rawValue) }
		let tabs = Array(split.tabIDs.prefix(MainIncomingSplit.maximumPanes))
		let cards = MainSpaceTransitionCardContent.SplitCards(orientation: split.orientation, fractions: Array(split.fractions.prefix(tabs.count)))
		let panes = zip(tabs, cards.frames(in: card.size)).map { tab, frame in
			BrowserPageAreaArrival.Pane(tabID: tab.rawValue, frame: frame.offsetBy(dx: card.minX, dy: card.minY))
		}
		return .init(spaceID: space, tabID: tab?.rawValue, panes: panes)
	}

	/// What the page area of the space coming in shows until its page moves in: its empty page
	/// when it has no tab selected, its Split View's panes when the tab is in a group, else a
	/// blank card.
	private func content(of space: UUID) -> MainSpaceTransitionCardContent {
		let tab = selectedTab(of: space)
		return .incoming(
			selectedTab: tab,
			split: store.sidebar.organization.splitShown(selecting: tab, in: .init(rawValue: space)),
			placeholds: placeholds
		)
	}

	/// The tab `space` shows once the window selects it from the space it shows now.
	private func selectedTab(of space: UUID) -> BrowserCore.Tab.ID? {
		store.sidebar.organization.selectedTab(switchingFrom: store.sidebar.spaceID, to: .init(rawValue: space))
	}

	/// Whether the window would show the same page area going from `from` to `to`: one tab, the
	/// same in both.
	private func showsSameTab(
		from: UUID,
		to: UUID
	) -> Bool {
		Self.showsSameTab(
			shown: store.viewer.item.tab?.id,
			isSplit: store.viewer.isSplit,
			incoming: store.sidebar.organization.selectedTab(switchingFrom: .init(rawValue: from), to: .init(rawValue: to))
		)
	}

	internal static func showsSameTab(
		shown: BrowserCore.Tab.ID?,
		isSplit: Bool,
		incoming: BrowserCore.Tab.ID?
	) -> Bool {
		guard !isSplit, let shown else { return false }
		return incoming == shown
	}

	/// Whether the window shows a placeholder for the tab, its page held by another window, as
	/// Page PiP's is (3 Dec 2026, Max: the Page PiP card disappeared in a transition, both ways).
	private func placeholds(_ tab: BrowserCore.Tab.ID) -> Bool {
		guard let environment = view?.environment, environment.suppressedBrowserTabs.contains(tab) else { return false }
		return environment.browserTabPlaceholder?.content(tab) != nil
	}

	/// The appearance of the space coming in, which its card draws in: the window's environment
	/// has the selected space's.
	private func appearance(of space: UUID) -> AppearanceOverride? {
		store.sidebar.organization.appearance(ofSpace: .init(rawValue: space))
	}

	/// The tab the space coming in shows.
	private func incomingTab() -> BrowserCore.Tab.ID? {
		spaces.flatMap { selectedTab(of: $0.to) }
	}

	/// The stage's page, once it's the selected tab of the space coming in and has drawn: it moves
	/// in from where the transition stands. A Split View coming in moves in pane by pane, each
	/// from its own stage (DEV-1529).
	private func takeIncoming() {
		guard !hasIncomingPage, !hasLanded, let view else { return }
		if case let .split(cards) = view.incomingContent {
			takeIncomingPanes(count: cards.fractions.count, in: view)
			return
		}
		stage.retry()
		guard
			let stageView = stage.stageView,
			let stagedTabID = stage.stagedTabID,
			incomingTab() == stagedTabID,
			view.movesIncomingPage,
			view.recedingPane(of: stagedTabID) == nil || view.movesIncomingLayer(of: stagedTabID),

			// The engine may have declined to stage the page: only a page on the stage moves in,
			// and until then the card standing in for it stays (3 Dec 2026: a WebKit page, and a
			// page playing video, weren't staged, and the transition moved an empty stage).
			!stageView.subviews.isEmpty,
			surface.hasFrame(stagedTabID)
		else { return }

		stage.recession = recession(of: stagedTabID)
		view.takeIncoming(stage: stageView, tab: stagedTabID)
		stage.isShownForTransition = true
		hasIncomingPage = true
		InteractionSignposts.spaceTransitionIncomingDrawn()
		#if DEBUG
		MainSpaceTransitionProbe.update { $0.incomingDrawn = true }
		#endif
	}

	/// Each pane of the Split View coming in whose page is on its stage and has drawn joins the
	/// page area coming in; until every pane has, the watch goes on.
	private func takeIncomingPanes(
		count: Int,
		in view: MainSpaceTransitionView
	) {
		let expected: [BrowserCore.Tab.ID] = incomingSplitTabs()
		for (index, pane) in paneStages.prefix(count).enumerated() {
			// Back within a moment of leaving, a page may still have been in its last host.
			pane.retry()
			guard
				let stageView = pane.stageView,
				let tabID = pane.stagedTabID,
				expected[safe: index] == tabID,
				!view.movesIncoming(stage: stageView),
				!stageView.subviews.isEmpty,
				surface.hasFrame(tabID),

				// A page behind a Peek comes in with its Peek, never a frame before it (DEV-1536).
				view.recedingPane(of: tabID) == nil || view.movesIncomingLayer(of: tabID)
			else { continue }

			pane.recession = recession(of: tabID)
			view.takeIncomingPane(stage: stageView, tab: tabID)
			pane.isShownForTransition = true
		}
		guard view.incomingPageCount >= count else { return }
		hasIncomingPage = true
		InteractionSignposts.spaceTransitionIncomingDrawn()
		#if DEBUG
		MainSpaceTransitionProbe.update { $0.incomingDrawn = true }
		#endif
	}

	/// The tabs of the Split View the space coming in shows, in its panes' order.
	private func incomingSplitTabs() -> [BrowserCore.Tab.ID] {
		guard let spaces else { return [] }
		let tab = selectedTab(of: spaces.to)
		return store.sidebar.organization.splitShown(selecting: tab, in: .init(rawValue: spaces.to)).map {
			Array($0.tabIDs.prefix(MainIncomingSplit.maximumPanes))
		} ?? []
	}

	private func watchIncoming() {
		watch?.cancel()
		watch = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: BrowserPageFrames.pollInterval)
				guard !Task.isCancelled, let self, self.spaces != nil, !self.hasLanded else { return }
				self.takeIncomingLayers()
				self.takeIncoming()
			}
		}
	}

	/// The layers of the space coming in that the window has drawn by now (DEV-1529): a Peek
	/// parked over one of the tabs it shows, coming back with it, in its tab content coming in
	/// (`MainIncomingTabContent`). Its card doesn't wait for its page to draw (DEV-1536): the page
	/// behind is receded from the first frame, and its card belongs over it. Meanwhile the card
	/// shows its page's picture, or its glass without one.
	private func takeIncomingLayers() {
		guard let view, let contentView = view.window?.contentView, let spaces else { return }
		let tabs = tabsShown(by: spaces.to)
		for host in BrowserLayerHostView.views(under: contentView) where host.isArriving {
			guard let tabID = host.tabID, tabs.contains(tabID) else { continue }
			view.takeIncomingLayer(host)
		}
	}

	/// The pages of the Peeks the window shows in its panes' tab content, which hand off with the
	/// panes' own (12 Dec 2026, Max: a Peek's page came back gray after a transition).
	private func shownLayerPages() -> [BrowserCore.Tab.ID] {
		guard let contentView = view?.window?.contentView else { return [] }
		return BrowserLayerHostView.views(under: contentView)
			.filter { !$0.isArriving }
			.flatMap { BrowserSurfacePages.pages(under: $0, in: $0) }
			.map(\.tabID)
	}

	/// At rest on `space`: every page is where it belongs, the page coming in on the stage over the
	/// card, until the window selects the space and its host takes the page.
	private func land(on space: UUID) {
		hasLanded = true
		watch?.cancel()
		InteractionSignposts.spaceTransitionLanded()
		#if DEBUG
		MainSpaceTransitionProbe.update { $0.landedOn = space }
		#endif
		view?.land()

		// At rest, a page that hasn't moved in shows in place as the stage presents it.
		stage.isHeldForTransition = false
		for pane in paneStages { pane.isHeldForTransition = false }
		if store.sidebar.spaceID.rawValue == space {
			handOver()
			handOff()
			return
		}

		// The window selects the space once the landed frame is drawn (`spaceSelected`), or not
		// at all if something else chose first.
		handOffWait?.cancel()
		handOffWait = Task { @MainActor [weak self] in
			try? await Task.sleep(for: Self.longestHandOff)
			guard !Task.isCancelled, let self else { return }
			self.finish()
		}
	}

	private func handOff() {
		handOffWait?.cancel()
		handOffWait = Task { @MainActor [weak self] in
			let start: ContinuousClock.Instant = .now
			while !Task.isCancelled, ContinuousClock.now - start < Self.longestHandOff {
				guard let self else { return }

				// Every pane's page, a Split View's taken from its pane's stage (DEV-1529), and every
				// Peek's page over them, is drawn and in its host before the stages stop showing.
				let tabIDs: [BrowserCore.Tab.ID] = self.store.viewer.panes.compactMap(\.item.tab?.id) + self.shownLayerPages()
				if tabIDs.contains(where: { !self.surface.hasFrame($0) || !self.hostHolds($0) }) {
					try? await Task.sleep(for: BrowserPageFrames.pollInterval)
					continue
				}
				break
			}

			// A frame for the selection's own update to reach the screen.
			try? await Task.sleep(for: BrowserPageFrames.pollInterval * 2)
			guard !Task.isCancelled, let self else { return }
			self.finish()
		}
	}

	/// Whether the window's host for `tab` holds its page's view, so the stage, which stops showing
	/// as the transition ends, no longer has it. A WebKit page always counts as drawn
	/// (`hasFrame`), so the transition ended on it alone, and a page still on the stage went out
	/// of sight with it until its host took it (3 Dec 2026: a WebKit page flashed to the empty
	/// card some 0.4 s after landing on its space, for 0.3 s).
	private func hostHolds(_ tab: BrowserCore.Tab.ID) -> Bool {
		guard let contentView = view?.window?.contentView else { return true }
		let hosts = BrowserSurfacePages.pages(under: contentView, in: contentView).filter { $0.tabID == tab }
		guard !hosts.isEmpty else { return true }
		return hosts.contains { $0.view?.subviews.isEmpty == false }
	}

	private func finish() {
		watch?.cancel()
		watch = nil
		handOffWait?.cancel()
		handOffWait = nil
		if let signpost {
			InteractionSignposts.spaceTransitionEnded(signpost)
			self.signpost = nil
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.ended = true }
			#endif
		}
		spaces = nil
		isSkipping = false
		hasLanded = false
		hasIncomingPage = false
		stage.isShownForTransition = false
		stage.isHeldForTransition = false
		for pane in paneStages {
			pane.isShownForTransition = false
			pane.isHeldForTransition = false
		}
		for pane in [stage] + paneStages { pane.recession = nil }
		if let pageAreaMotion {
			if pageAreaMotion.isMoving { pageAreaMotion.isMoving = false }
			if pageAreaMotion.cardFrame != nil { pageAreaMotion.cardFrame = nil }
			if pageAreaMotion.hidesPlace { pageAreaMotion.hidesPlace = false }
			if pageAreaMotion.arrival != nil { pageAreaMotion.arrival = nil }
		}
		if isActive { isActive = false }
		view?.end()
	}
}

extension MainSpaceTransition: SidebarPageTransitionRenderer {
	internal func pageTransition(_ step: SidebarPageTransitionStep) {
		switch step {
		case let .show(from, to, direction, progress):
			guard begin(from: from, to: to) else { return }
			view?.show(style: style, direction: direction, progress: progress)
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.shownFrames += 1 }
			#endif

		case let .play(from, to, direction, progresses, interval):
			guard begin(from: from, to: to) else { return }
			view?.play(style: style, direction: direction, progresses: progresses, every: interval)
			#if DEBUG
			MainSpaceTransitionProbe.update { $0.landings += 1 }
			#endif

		case let .rest(from, space):
			guard !isSkipping, spaces != nil else {
				isSkipping = false
				return
			}
			if space == from {
				#if DEBUG
				MainSpaceTransitionProbe.update { $0.landedOn = space }
				#endif
				finish()
			} else {
				land(on: space)
			}
		}
	}
}

// MARK: - The view

/// What a page area of the transition's own shows (DEV-1433).
internal enum MainSpaceTransitionCardContent: Equatable, Sendable {
	/// A page: its own view moves, and the card only stands in, blank, until it can.
	case page

	/// The space's empty page, which no page view draws: the card draws it.
	case emptyPage

	/// Split View's panes, which move themselves.
	case panes

	/// A Split View coming in (DEV-1537): a blank card for each pane, laid out as the window lays
	/// the group out. Each pane's page moves in over its card from a stage of its own once it has
	/// drawn (DEV-1529).
	case split(SplitCards)

	/// What a tab shows in place of its page while another window holds it, such as Page PiP's
	/// (`browserTabPlaceholder`): no page view draws it, so the card does, as the window does.
	case placeholder(BrowserCore.Tab.ID)

	/// What the page area of a space shows: its pane's page, Split View's panes, the empty page
	/// when nothing is selected, or the tab's placeholder when `placeholds` says another window
	/// holds its page.
	internal static func of(
		selectedTab: BrowserCore.Tab.ID?,
		isSplit: Bool,
		placeholds: (BrowserCore.Tab.ID) -> Bool = { _ in false }
	) -> Self {
		if isSplit { return .panes }
		guard let selectedTab else { return .emptyPage }
		return placeholds(selectedTab) ? .placeholder(selectedTab) : .page
	}

	/// What the page area of the space coming in shows: as `of(selectedTab:isSplit:placeholds:)`,
	/// with the Split View group `split` it shows as its panes' cards (DEV-1537).
	internal static func incoming(
		selectedTab: BrowserCore.Tab.ID?,
		split: SplitGroup?,
		placeholds: (BrowserCore.Tab.ID) -> Bool = { _ in false }
	) -> Self {
		if let split { return .split(.init(orientation: split.orientation, fractions: split.fractions)) }
		return .of(selectedTab: selectedTab, isSplit: false, placeholds: placeholds)
	}

	/// Whether the stage's one page may move in as this page area: not as a Split View's
	/// (DEV-1537).
	internal var takesStagedPage: Bool {
		switch self {
		case .page, .emptyPage, .placeholder: true
		case .panes, .split: false
		}
	}

	/// Whether the card draws the page card's hairline around all of it: not around Split View's
	/// panes, each a card of its own.
	internal var hasOneHairline: Bool {
		switch self {
		case .page, .emptyPage, .placeholder: true
		case .panes, .split: false
		}
	}

	/// Whether the card draws something of its own as the page area leaving, where no page view
	/// moves.
	internal var drawsItself: Bool {
		switch self {
		case .emptyPage, .placeholder, .split: true
		case .page, .panes: false
		}
	}

	/// The panes of a Split View coming in (DEV-1537), as the window lays them out.
	internal struct SplitCards: Equatable, Sendable {
		internal var orientation: BrowserSpacePresentation.Orientation
		internal var fractions: [Double]

		/// Each pane's card in a page area of `size`: the panes' extents from `SplitLayout`, with
		/// the divider's gap between them, as `ViewerView` lays them out.
		internal func frames(in size: CGSize) -> [CGRect] {
			let horizontal = orientation == .horizontal
			let length = Double(horizontal ? size.width : size.height)
			var offset: CGFloat = 0
			return SplitLayout.extents(fractions, length: length).map { extent in
				let extent = CGFloat(extent)
				defer { offset += extent + CGFloat(SplitLayout.dividerLength) }
				return horizontal
				? CGRect(x: offset, y: 0, width: extent, height: size.height)
				: CGRect(x: 0, y: offset, width: size.width, height: extent)
			}
		}
	}
}

extension Array {
	fileprivate subscript(safe index: Int) -> Element? {
		indices.contains(index) ? self[index] : nil
	}
}

extension BrowserOrganization {
	/// The Split View group `space` shows once it selects `tab` (DEV-1537): the group holding the
	/// tab, in that space, with every member there, as the window lays it out when the space is
	/// selected (`splitGroupSynchronization`).
	internal func splitShown(
		selecting tab: BrowserCore.Tab.ID?,
		in space: Space.ID
	) -> SplitGroup? {
		guard
			let tab,
			let group = split(containing: tab),
			group.spaceID == space,
			group.tabIDs.count > 1,
			group.tabIDs.allSatisfy({ tabs[id: $0] != nil })
		else { return nil }
		return group
	}
}

/// Over the page card, a page card's margin wider and clipped there: the cards of the
/// transition's own (an empty page, or a blank stand-in for a page coming in that hasn't drawn),
/// and, while the page area moves, the one thing a click or a scroll over it reaches. It moves the
/// real pages' views by their layers (`MainPageMover`).
internal final class MainSpaceTransitionView: NSView {
	private let outgoing: MainSpaceTransitionCardView
	private let incoming: MainSpaceTransitionCardView

	/// The pages leaving, and the pages coming in once each has drawn: the stage's page, or each
	/// pane's of a Split View coming in (DEV-1529).
	private var outgoingPages: [MainPageMover] = []
	private var incomingPages: [MainPageMover] = []

	/// What else of the space leaving moves with its pages, in layers of its own: the Peeks in its
	/// tabs' content (DEV-1529).
	private var outgoingLayers: [MainPageMover] = []

	/// Everything leaving that moves.
	private var leaving: [MainPageMover] { outgoingPages + outgoingLayers }

	/// What else of the space coming in moves in with its pages, in layers of its own: the Peeks
	/// parked over its tabs, coming back with them (DEV-1529).
	private var incomingLayers: [(host: BrowserLayerHostView, mover: MainPageMover)] = []

	/// Everything coming in that moves.
	private var arriving: [MainPageMover] { incomingPages + incomingLayers.map(\.mover) }

	/// What the page area coming in shows of its own until its page moves in.
	internal private(set) var incomingContent: MainSpaceTransitionCardContent = .page

	/// Whether the page area leaving keeps its place, the see-through ground under the card coming
	/// in: a Split View's panes leave none (DEV-1537), so a see-through card coming in draws the
	/// ground itself.
	private var keepsPlace: Bool = true

	/// The appearance of the space coming in, when it isn't the selected one's.
	private var incomingAppearance: AppearanceOverride?

	/// The tabs the page area coming in shows, in its panes' order, and those behind a Peek that
	/// comes in with them (DEV-1536).
	private var incomingTabs: [BrowserCore.Tab.ID] = []
	private var recedingTabs: Set<BrowserCore.Tab.ID> = []

	/// The headers of the panes coming in, from when they were last behind their Peeks.
	private var incomingHeaders: [BrowserCore.Tab.ID: CGImage] = [:]

	/// Where the page area coming in stands now, for a page that joins it mid-way.
	private var incomingCard: SpaceTransitionCard = .resting

	/// The panes leaving, pictured as the transition set out (DEV-1529): their headers travel as
	/// these with their pages, and the space keeps them for coming back.
	internal private(set) var outgoingPictures: [MainPanePicture] = []


	/// The page card, in this view, from the stage that lies over it.
	private var cardRect: CGRect = .zero

	/// The hairline of the page area leaving and of the one coming in, opaque
	/// (`MainSpaceTransitionView.hairline(appearance:)`).
	private var outgoingHairline: CGColor?
	private var incomingHairline: CGColor?

	/// Whether the page card's own parts have hidden, so the cards' hairlines and the
	/// transition's own cards show: until then the window still draws the card as at rest, and
	/// both at once would draw it twice (`reveal()`).
	internal private(set) var isRevealed: Bool = false

	/// Whether clicks, scrolls and plain keys stop here.
	private var intercepts: Bool = false
	private var keyMonitor: Any?

	/// The landing of the page area coming in, for a page that joins it mid-way.
	private var incomingLanding: (start: CFTimeInterval, interval: TimeInterval, cards: [SpaceTransitionCard])?

	/// The window's environment, which the cards' SwiftUI content draws with.
	internal var environment: EnvironmentValues = .init()

	/// Where the page area coming in stands now.
	internal var incomingPlace: SpaceTransitionCard { incomingCard }

	/// The page card, where the page areas rest.
	internal var cardFrame: CGRect { cardRect }

	/// The page card, from the window content's top-left: where the page coming in rests
	/// (DEV-1517).
	internal var cardFromTop: CGRect? { fromTop(cardRect) }

	private func fromTop(_ local: CGRect) -> CGRect? {
		guard let contentView = window?.contentView else { return nil }
		let rect = contentView.convert(local, from: self)
		return .init(
			x: rect.minX,
			y: contentView.isFlipped ? rect.minY : contentView.bounds.height - rect.maxY,
			width: rect.width,
			height: rect.height
		)
	}

	/// Where each page leaving is, in the card's coordinates.
	internal var outgoingFrames: [CGRect] {
		outgoingPages.compactMap { $0.frame(in: self) }.map { $0.offsetBy(dx: -cardRect.minX, dy: -cardRect.minY) }
	}

	/// Whether the stage's page is moving in.
	internal var hasIncomingPage: Bool { !incomingPages.isEmpty }

	/// How many pages are moving in: one, or each pane of a Split View that has joined (DEV-1529).
	internal var incomingPageCount: Int { incomingPages.count }

	/// Whether `stage`'s page is moving in.
	internal func movesIncoming(stage: NSView) -> Bool {
		incomingPages.contains { $0.movingView === stage }
	}

	/// Whether the stage's page may move in as the page area coming in: not as a Split View's
	/// (DEV-1537).
	internal var movesIncomingPage: Bool { incomingContent.takesStagedPage }

	/// The card standing in for the page area coming in.
	internal var incomingCardView: MainSpaceTransitionCardView { incoming }

	/// Whether the card coming in draws the page card's ground itself, with no place under it.
	internal var incomingDrawsGround: Bool { !keepsPlace }

	/// Whether a card of the transition's own is up.
	internal var showsOwnCards: Bool { !outgoing.isHidden || !incoming.isHidden }

	/// The views of the pages moving now.
	private var movingViews: [NSView] {
		(leaving + arriving).compactMap(\.movingView)
	}

	internal init() {
		self.outgoing = .init(frame: .zero)
		self.incoming = .init(frame: .zero)
		super.init(frame: .zero)
		wantsLayer = true
		layer?.masksToBounds = true
		for card in [outgoing, incoming] {
			card.frame = bounds
			card.autoresizingMask = [.width, .height]
			card.isHidden = true
			addSubview(card)
		}
		setAccessibilityElement(false)
		setAccessibilityHidden(true)
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	isolated deinit {
		if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
	}

	// MARK: Input

	/// While the page area moves, every click and scroll over it stops here; at rest, none does.
	internal override func hitTest(_ point: NSPoint) -> NSView? {
		intercepts && frame.contains(point) ? self : nil
	}

	internal override func mouseDown(with event: NSEvent) {}
	internal override func mouseUp(with event: NSEvent) {}
	internal override func mouseDragged(with event: NSEvent) {}
	internal override func rightMouseDown(with event: NSEvent) {}
	internal override func otherMouseDown(with event: NSEvent) {}
	internal override func scrollWheel(with event: NSEvent) {}
	internal override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

	private func intercept(_ on: Bool) {
		guard intercepts != on else { return }
		intercepts = on
		if on {
			// Keys without ⌘, ⌥ or ⌃ go to the focused page: they stop while it moves. Shortcuts
			// still work, so ⌥⌘→ pressed again goes on to the next space.
			// Only a key for a moving page stops: one for the address or the command bar, opened
			// by a shortcut meanwhile, goes on.
			keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
				guard
					let self,
					event.window === self.window,
					event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
					let responder = self.window?.firstResponder as? NSView,
					self.movingViews.contains(where: { responder.isDescendant(of: $0) })
				else { return event }
				return nil
			}
		} else if let keyMonitor {
			NSEvent.removeMonitor(keyMonitor)
			self.keyMonitor = nil
		}
	}

	private func withoutActions(_ change: () -> Void) {
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		change()
		CATransaction.commit()
	}

	/// The page card's ground at `size`, in the window's environment and `appearance`, the space's
	/// own when it isn't the selected one's: the same SwiftUI view the card draws, drawn once, so
	/// it matches in light, dark and every space's theme and costs nothing on a frame.
	private func ground(
		size: CGSize,
		appearance: AppearanceOverride?
	) -> CGImage? {
		guard size.width > 0, size.height > 0 else { return nil }
		let environment = environment
		let renderer = ImageRenderer(content:
			BrowserPageGround(opacity: 1, isTranslucent: false)
				.frame(width: size.width, height: size.height)
				.spaceAppearance(appearance)
				.transformEnvironment(\.self) { $0 = environment }
		)
		renderer.scale = window?.backingScaleFactor ?? 2
		return renderer.cgImage
	}

	/// The page card's hairline in `appearance`, opaque: the colour the see-through hairline shows
	/// at rest over the empty page's card and the window's background, composited once (3 Dec
	/// 2026, Max: "make outer stroke 'baked' (basically it just need a color with opacity 1)"). A
	/// moving card draws it, so where two cards meet neither shows the other through its edge.
	/// Drawn from the same SwiftUI views the window draws, so it follows light, dark and every
	/// space's tint.
	internal func hairline(appearance: AppearanceOverride?) -> CGColor? {
		Self.hairline(environment: environment, appearance: appearance)
	}

	internal static func hairline(
		environment: EnvironmentValues,
		appearance: AppearanceOverride?
	) -> CGColor? {
		let renderer = ImageRenderer(content:
			// The card's ground and the viewer's, as the window draws an empty page at rest.
			ZStack {
				BrowserChromeBackground(textured: false)
				BrowserEmptyPageGround()
				BrowserEmptyPageGround()
				Rectangle().fill(BrowserTheme.pageBorder)
			}
			.frame(width: 4, height: 4)

			// As at rest: the window's background and the card's ground as they stand, not as a
			// swipe between spaces turns them.
			.environment(\.browserChromeReveal, nil)
			.environment(\.browserPageReveal, nil)
			.spaceAppearance(appearance)
			.transformEnvironment(\.self) { $0 = environment }
		)
		renderer.scale = 1
		guard
			let image = renderer.cgImage,
			let space = CGColorSpace(name: CGColorSpace.sRGB)
		else { return nil }
		var pixel: [UInt8] = [0, 0, 0, 0]
		let drawn: Bool = pixel.withUnsafeMutableBytes { bytes in
			guard let context = CGContext(
				data: bytes.baseAddress,
				width: 1,
				height: 1,
				bitsPerComponent: 8,
				bytesPerRow: 4,
				space: space,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			) else { return false }

			// The middle pixel, clear of any edge.
			context.interpolationQuality = .none
			context.draw(image, in: CGRect(x: -CGFloat(image.width / 2), y: -CGFloat(image.height / 2), width: CGFloat(image.width), height: CGFloat(image.height)))
			return true
		}
		guard drawn else { return nil }
		return CGColor(
			colorSpace: space,
			components: [CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255, 1]
		)
	}

	/// The page card's centre, in the window.
	private var cardCentreInWindow: CGPoint {
		convert(CGPoint(x: cardRect.midX, y: cardRect.midY), to: nil)
	}

	// MARK: Transition

	/// Sets out: the hosts showing `pages` over the page card move from here as the page area
	/// leaving, or `outgoingContent`'s card for an empty page; the page area coming in shows
	/// `incomingContent` until its page moves in. `isRevealed`: whether the page card's own parts
	/// have hidden already (`reveal()`).
	internal func begin(
		stage: NSView?,
		pages: Set<BrowserCore.Tab.ID>,
		outgoingContent: MainSpaceTransitionCardContent,
		incomingContent: MainSpaceTransitionCardContent,
		incomingAppearance: AppearanceOverride?,
		isRevealed revealed: Bool,
		paneOrder: [BrowserCore.Tab.ID] = [],
		headerHeights: [BrowserCore.Tab.ID: CGFloat] = [:],
		incomingPictures: [MainPanePicture] = [],
		incomingTabs: [BrowserCore.Tab.ID] = [],
		recedingTabs: Set<BrowserCore.Tab.ID> = []
	) {
		guard layer != nil, let contentView = window?.contentView else { return }
		if let stage {
			cardRect = stage.convert(stage.bounds, to: self)
		} else {
			cardRect = bounds.insetBy(dx: BrowserMetrics.PageCard.inset, dy: BrowserMetrics.PageCard.inset)
		}
		self.incomingContent = incomingContent
		self.incomingAppearance = incomingAppearance
		self.incomingTabs = incomingTabs
		self.recedingTabs = recedingTabs
		// Panes coming in behind their Peeks are scaled back, and the place would show around them
		// until the hand-off took it away (DEV-1536).
		keepsPlace = SpaceTransitionPlace.keepsPlace(isSplit: outgoingContent == .panes) && recedingTabs.isEmpty
		let centre: CGPoint = cardCentreInWindow
		outgoingHairline = hairline(appearance: nil)
		incomingHairline = hairline(appearance: incomingAppearance)
		isRevealed = revealed
		let pageViews: [(tabID: BrowserCore.Tab.ID, view: NSView, frame: CGRect)] = BrowserSurfacePages.pages(under: contentView, in: self)
			.filter { pages.contains($0.tabID) && $0.frame.intersects(cardRect) }
			.compactMap { page in page.view.map { (page.tabID, $0, page.frame) } }

		// The Peeks over the pages leaving go with them, each in its own layer (DEV-1529).
		let peeks = BrowserLayerHostView.views(under: contentView).filter { host in
			guard !host.isArriving, let tabID = host.tabID else { return false }
			return pages.contains(tabID) && host.convert(host.bounds, to: self).intersects(cardRect)
		}
		let scales: [BrowserCore.Tab.ID: CGFloat] = Dictionary(
			pageViews.map { ($0.tabID, $0.view.bounds.width > 0 ? $0.frame.width / $0.view.bounds.width : 1) }
		) { first, _ in first }

		// Pictured before anything hides: the headers are still drawn. A Peek lies over its pane's
		// header, which is pictured without it (DEV-1536).
		outgoingPictures = Self.pictures(
			of: pageViews.map { ($0.tabID, $0.frame) },
			order: paneOrder,
			headerHeights: headerHeights,
			scales: scales,
			card: cardRect
		) { [weak self] rect in self?.picture(of: rect, in: contentView, without: peeks) }
		let receded: Set<BrowserCore.Tab.ID> = Set(outgoingPictures.filter(\.isReceded).map(\.tabID))
		withoutActions {
			takeOutgoing(
				pageViews.map(\.view),
				centre: centre,
				withoutHairline: Set(pageViews.filter { receded.contains($0.tabID) }.map { ObjectIdentifier($0.view) })
			)

			// A tab with no page view of its own, a chat, leaves as a blank card: what it shows
			// hides while the page area moves.
			let drawsItself: Bool = outgoingContent.drawsItself || outgoingContent == .page && outgoingPages.isEmpty
			let headers: [MainPanePicture] = outgoingPictures.filter { $0.header != nil && !$0.isReceded }.map(\.headerOnly)
			outgoing.prepare(
				in: cardRect,
				content: outgoingContent,
				hairline: outgoingHairline,
				drawsGround: !keepsPlace && outgoingContent != .panes,
				pictures: headers,
				drawsContent: drawsItself,
				environment: environment
			)
			outgoing.isHidden = !drawsItself && headers.isEmpty
			outgoing.isRevealed = revealed
			outgoing.place(.resting)
			incoming.prepare(
				in: cardRect,
				content: incomingContent,
				hairline: incomingHairline,
				appearance: incomingAppearance,
				drawsGround: !keepsPlace,
				pictures: placed(incomingPictures, for: incomingContent),
				recedingPanes: recedingPanes,
				environment: environment
			)
			incoming.isHidden = false
			incoming.isRevealed = revealed
			incomingCard = .init(translation: bounds.width * 2, scale: 1, dim: 0)
			incoming.place(incomingCard)

			takeOutgoingLayers(peeks, centre: centre)
		}
		intercept(true)
	}

	/// The pages' views leaving, which move from here inside the page card.
	internal func takeOutgoing(
		_ views: [NSView],
		centre: CGPoint,
		withoutHairline: Set<ObjectIdentifier> = []
	) {
		outgoingPages = views.compactMap { view in
			MainPageMover(
				view,
				centre: centre,
				ground: ground(size: view.bounds.size, appearance: nil),
				hairline: withoutHairline.contains(ObjectIdentifier(view)) ? nil : outgoingHairline
			)
		}
		for page in outgoingPages { page.isRevealed = isRevealed }
	}

	/// The layers leaving with the pages (`BrowserLayerHostView`), moved as they are: no ground,
	/// hairline or clip of their own, and only their card darkens (DEV-1529).
	internal func takeOutgoingLayers(
		_ views: [BrowserLayerHostView],
		centre: CGPoint
	) {
		outgoingLayers = views.compactMap { view in
			let picture = outgoingPictures.first { $0.tabID == view.tabID && $0.isReceded }
			return MainPageMover(
				view,
				centre: centre,
				shade: (view.shade, view.shadeCornerRadius),
				backdrop: picture.map {
					backdrop(pane: $0.frame, header: $0.header, headerHeight: $0.headerHeight, hairline: outgoingHairline)
				}
			)
		}
		for layer in outgoingLayers { layer.isRevealed = isRevealed }
	}

	/// How many layers other than pages leave with them.
	internal var outgoingLayerCount: Int { outgoingLayers.count }

	/// The space coming in changed: its card starts over with `content`.
	internal func retarget(
		incomingContent: MainSpaceTransitionCardContent,
		incomingAppearance: AppearanceOverride?,
		incomingPictures: [MainPanePicture] = [],
		incomingTabs: [BrowserCore.Tab.ID] = [],
		recedingTabs: Set<BrowserCore.Tab.ID> = []
	) {
		self.incomingContent = incomingContent
		self.incomingAppearance = incomingAppearance
		self.incomingTabs = incomingTabs
		self.recedingTabs = recedingTabs
		incomingHairline = hairline(appearance: incomingAppearance)
		withoutActions {
			for page in incomingPages { page.restore() }
			incomingPages = []
			dropIncomingLayers()
			incoming.prepare(
				in: cardRect,
				content: incomingContent,
				hairline: incomingHairline,
				appearance: incomingAppearance,
				drawsGround: !keepsPlace,
				pictures: placed(incomingPictures, for: incomingContent),
				recedingPanes: recedingPanes,
				environment: environment
			)
			incoming.isHidden = false
			incoming.isRevealed = isRevealed
			incoming.place(incomingCard)
		}
	}

	/// The panes' pictures of the page area coming in, where its card lays its panes out now: a
	/// Split View's as the window lays the group out, a page's over the whole card.
	private func placed(
		_ pictures: [MainPanePicture],
		for content: MainSpaceTransitionCardContent
	) -> [MainPanePicture] {
		let size: CGSize = cardRect.size
		incomingHeaders = Dictionary(
			pictures.compactMap { picture in picture.isReceded ? picture.header.map { (picture.tabID, $0) } : nil }
		) { first, _ in first }

		// A header behind a Peek is on the Peek's own layer, and one pictured behind a Peek that
		// has closed since would be small and dim.
		let pictures = pictures.map { picture in
			var picture = picture
			if recedingTabs.contains(picture.tabID) || picture.isReceded { picture.header = nil }
			picture.isReceded = recedingTabs.contains(picture.tabID)
			return picture
		}
		switch content {
		case let .split(cards):
			let frames = cards.frames(in: size)
			guard frames.count == pictures.count else { return [] }
			return zip(pictures, frames).map { picture, frame in
				var placed = picture
				placed.frame = frame
				return placed
			}

		case .page:
			guard pictures.count == 1, var picture = pictures.first else { return [] }
			picture.frame = .init(origin: .zero, size: size)
			return [picture]

		case .emptyPage, .panes, .placeholder:
			return []
		}
	}

	/// The pane coming in that shows `tab`, in the page card from its top-left.
	private func incomingPane(of tab: BrowserCore.Tab.ID) -> CGRect? {
		switch incomingContent {
		case let .split(cards):
			let frames = cards.frames(in: cardRect.size)
			guard let index = incomingTabs.firstIndex(of: tab), frames.indices.contains(index) else { return nil }
			return frames[index]

		case .page:
			return incomingTabs.first == tab ? .init(origin: .zero, size: cardRect.size) : nil

		case .emptyPage, .panes, .placeholder:
			return nil
		}
	}

	/// The same, for a pane that comes in behind a Peek (DEV-1536).
	internal func recedingPane(of tab: BrowserCore.Tab.ID) -> CGRect? {
		recedingTabs.contains(tab) ? incomingPane(of: tab) : nil
	}

	private var recedingPanes: [CGRect] {
		incomingTabs.compactMap(recedingPane(of:))
	}

	/// A pane's frame in the window, from its frame in the page card's top-left.
	private func windowFrame(ofPane pane: CGRect) -> CGRect {
		convert(CGRect(x: cardRect.minX + pane.minX, y: cardRect.maxY - pane.maxY, width: pane.width, height: pane.height), to: nil)
	}

	/// What stands around a page behind a Peek, on the Peek's layer: its pane's header, pictured,
	/// and the hairline, which stays sharp.
	private func backdrop(
		pane: CGRect,
		header: CGImage?,
		headerHeight: CGFloat,
		hairline: CGColor?
	) -> MainPageMover.Backdrop {
		let scale: CGFloat = BrowserMetrics.Peek.backgroundScale(in: pane.size)
		let frame = windowFrame(ofPane: pane)
		return .init(
			frame: frame.insetBy(dx: frame.width * (1 - scale) / 2, dy: frame.height * (1 - scale) / 2),
			header: header,
			headerHeight: headerHeight * scale,
			hairline: hairline,
			cornerRadius: BrowserMetrics.PageCard.cornerRadius * scale
		)
	}

	/// The panes showing `pages` (each tab's page view's frame in a view with y up, as this one),
	/// in `order`, each with the header over it, `headerHeights` tall, pictured by `picture` (given
	/// the header's rect in that view). Each pane's frame is in `card`, from its top-left, and as
	/// it is with no Peek over it: `scales` says how far back each page behind a Peek is drawn.
	internal static func pictures(
		of pages: [(tabID: BrowserCore.Tab.ID, frame: CGRect)],
		order: [BrowserCore.Tab.ID],
		headerHeights: [BrowserCore.Tab.ID: CGFloat],
		scales: [BrowserCore.Tab.ID: CGFloat] = [:],
		card: CGRect,
		picture: (CGRect) -> CGImage?
	) -> [MainPanePicture] {
		let ordered: [BrowserCore.Tab.ID] = order.isEmpty ? pages.map(\.tabID) : order
		return ordered.compactMap { tab in
			guard let page = pages.first(where: { $0.tabID == tab }) else { return nil }
			let height: CGFloat = headerHeights[tab] ?? 0
			let drawn: CGFloat = scales[tab] ?? 1
			let isReceded: Bool = drawn > 0 && drawn < 0.999
			let scale: CGFloat = isReceded ? drawn : 1
			let header = CGRect(x: page.frame.minX, y: page.frame.maxY, width: page.frame.width, height: height * scale)
			let shown = page.frame.union(header)

			// Back to its full size, about its centre, as it recedes.
			let pane = shown.insetBy(dx: shown.width * (1 - 1 / scale) / 2, dy: shown.height * (1 - 1 / scale) / 2)
			return .init(
				tabID: tab,
				frame: .init(x: pane.minX - card.minX, y: card.maxY - pane.maxY, width: pane.width, height: pane.height),
				headerHeight: height,
				header: height > 0 ? picture(header) : nil,
				isReceded: isReceded
			)
		}
	}

	/// What the window draws at `rect` in this view, now, without `covers` over it: its SwiftUI
	/// parts, not an engine's page. The covers' layers alone go for the picture, and are back before
	/// anything reaches the screen: hiding their views would tell the pages in them they're hidden.
	private func picture(
		of rect: CGRect,
		in contentView: NSView,
		without covers: [NSView] = []
	) -> CGImage? {
		let covering: [(layer: CALayer, opacity: Float)] = covers.compactMap { $0.layer }.map { ($0, $0.opacity) }
		withoutActions { for cover in covering { cover.layer.opacity = 0 } }
		defer { withoutActions { for cover in covering { cover.layer.opacity = cover.opacity } } }

		let area: CGRect = contentView.convert(rect, from: self).integral
		guard area.width >= 1, area.height >= 1, let bitmap = contentView.bitmapImageRepForCachingDisplay(in: area)
		else { return nil }
		contentView.cacheDisplay(in: area, to: bitmap)
		return bitmap.cgImage
	}

	/// The stage's page moves in from where the page area coming in stands; the card standing in
	/// for it goes.
	internal func takeIncoming(
		stage: NSView,
		tab: BrowserCore.Tab.ID? = nil
	) {
		withoutActions {
			for page in incomingPages { page.restore() }
			incomingPages = []
			join(stage, tab: tab)
			if incomingContent == .page { incoming.isHidden = true }
		}
	}

	/// A layer of the space coming in, a Peek parked over one of its tabs, moves in with its page
	/// from where the page area coming in stands, and shows (DEV-1529).
	internal func takeIncomingLayer(_ host: BrowserLayerHostView) {
		guard !incomingLayers.contains(where: { $0.host === host }) else { return }
		withoutActions {
			let pane: CGRect? = host.tabID.flatMap(recedingPane(of:))
			guard let mover = MainPageMover(
				host,
				centre: cardCentreInWindow,
				shade: (host.shade, host.shadeCornerRadius),
				backdrop: pane.map {
					backdrop(
						pane: $0,
						header: host.tabID.flatMap { incomingHeaders[$0] },
						headerHeight: BrowserMetrics.PaneHeader.height,
						hairline: incomingHairline
					)
				}
			) else { return }
			mover.isRevealed = isRevealed
			mover.place(incomingCard)
			playRemainingLanding(on: mover)
			incomingLayers.append((host, mover))
			host.isShownForTransition = true
		}
	}

	/// Whether a layer of `tab`'s, its Peek's, is moving in.
	internal func movesIncomingLayer(of tab: BrowserCore.Tab.ID) -> Bool {
		incomingLayers.contains { $0.host.tabID == tab }
	}

	/// How many layers other than pages are moving in.
	internal var incomingLayerCount: Int { incomingLayers.count }

	/// Every layer moving in goes back as it was, out of sight again.
	private func dropIncomingLayers() {
		for layer in incomingLayers {
			layer.mover.restore()
			layer.host.isShownForTransition = false
		}
		incomingLayers = []
	}

	/// Mid-landing, something joining the page area coming in goes on from where the landing is.
	private func playRemainingLanding(on mover: MainPageMover) {
		guard let incomingLanding else { return }
		let elapsed: CFTimeInterval = CACurrentMediaTime() - incomingLanding.start
		let index: Int = min(max(Int(elapsed / incomingLanding.interval), 0), incomingLanding.cards.count - 1)
		let remaining = Array(incomingLanding.cards[index...])
		if remaining.count > 1 {
			mover.play(remaining, duration: incomingLanding.interval * Double(remaining.count - 1))
		}
	}

	/// A pane's stage of the Split View coming in moves in, once its page has drawn (DEV-1529):
	/// at its pane's page, over that pane's blank card, from where the page area coming in stands.
	/// Panes join one by one; a pane whose page hasn't drawn keeps its blank card meanwhile.
	internal func takeIncomingPane(
		stage: NSView,
		tab: BrowserCore.Tab.ID? = nil
	) {
		guard !movesIncoming(stage: stage) else { return }
		withoutActions { join(stage, tab: tab) }
	}

	private func join(
		_ stage: NSView,
		tab: BrowserCore.Tab.ID?
	) {
		let centre: CGPoint = cardCentreInWindow
		let receding: CGRect? = tab.flatMap(recedingPane(of:))
		guard let page = MainPageMover(
			stage,
			centre: centre,
			ground: ground(size: stage.bounds.size, appearance: incomingAppearance),
			hairline: receding == nil ? incomingHairline : nil,
			recession: receding.map { pane in
				let frame = windowFrame(ofPane: pane)
				return (BrowserMetrics.Peek.backgroundScale(in: pane.size), CGPoint(x: frame.midX, y: frame.midY))
			}
		) else { return }
		page.isRevealed = isRevealed
		page.place(incomingCard)

		// Dimmed behind its Peek, the page would show its picture and its blank card through it.
		if receding != nil, let page = page.frame(in: self) {
			let inCard = CGRect(x: page.minX - cardRect.minX, y: cardRect.maxY - page.maxY, width: page.width, height: page.height)
			incoming.uncover(inCard)
		}

		// Mid-landing, it goes on from where the landing is now.
		playRemainingLanding(on: page)
		incomingPages.append(page)
	}

	internal func show(
		style: SpaceTransitionStyle,
		direction: CGFloat,
		progress: CGFloat
	) {
		incomingLanding = nil
		let cards = SpaceTransitionLayout.cards(style: style, progress: progress, direction: direction, width: cardRect.width)
		incomingCard = cards.incoming
		withoutActions {
			for page in leaving { page.place(cards.outgoing) }
			for page in arriving { page.place(cards.incoming) }
			outgoing.place(cards.outgoing)
			incoming.place(cards.incoming)
		}
	}

	/// Hands the landing to the render server, as the sidebar's pages are (`SidebarSlidLayerView`).
	internal func play(
		style: SpaceTransitionStyle,
		direction: CGFloat,
		progresses: [CGFloat],
		every interval: TimeInterval
	) {
		guard let last = progresses.last else { return }
		guard progresses.count > 1 else {
			show(style: style, direction: direction, progress: last)
			return
		}
		let frames = progresses.map {
			SpaceTransitionLayout.cards(style: style, progress: $0, direction: direction, width: cardRect.width)
		}
		let duration: TimeInterval = interval * Double(progresses.count - 1)
		let outgoingCards = frames.map(\.outgoing)
		let incomingCards = frames.map(\.incoming)
		incomingCard = incomingCards[incomingCards.count - 1]
		incomingLanding = (CACurrentMediaTime(), interval, incomingCards)
		withoutActions {
			for page in leaving { page.play(outgoingCards, duration: duration) }
			for page in arriving { page.play(incomingCards, duration: duration) }
			outgoing.play(outgoingCards, duration: duration)
			incoming.play(incomingCards, duration: duration)
		}
	}

	/// Landed: the page coming in is in place, on the stage over the card until the window's host
	/// takes it, and the transition's own card coming in stands until the hand-off. The pages
	/// leaving stay off to the side until `handOver()`.
	internal func land() {
		incomingLanding = nil
		withoutActions {
			for page in arriving { page.place(.resting) }
			outgoing.isHidden = true
			outgoing.clear()
			incoming.place(.resting)
		}
		intercept(false)
	}

	/// The pages leaving go back to their places, in the update that selects the space. The Peeks
	/// coming in are in their panes from then on, over the panes' own headers: what their layers
	/// carried around the pages behind them goes (DEV-1536).
	internal func handOver() {
		withoutActions {
			for layer in incomingLayers { layer.mover.dropBackdrop() }
			for page in leaving { page.restore() }
			outgoingPages = []
			outgoingLayers = []
		}
	}

	/// Every page's layer as it was, now.
	internal func restore() {
		incomingLanding = nil
		withoutActions {
			for page in leaving { page.restore() }
			outgoingPages = []
			outgoingLayers = []
			for page in incomingPages { page.restore() }
			incomingPages = []
			dropIncomingLayers()
		}
		intercept(false)
	}

	/// Every page back as it was and the transition's own cards gone, at once: by now the window
	/// shows the same thing under them.
	internal func end() {
		restore()
		dropOwnCards()
		isRevealed = false
	}

	/// The page card's own parts have hidden (`MainSpaceTransitionOverlay`), in this same update:
	/// the cards' hairlines and the transition's own cards show from here. Shown as the transition
	/// set out, a turn before, they lay over the card the window still drew, and the card's
	/// see-through ground and hairline were drawn twice (3 Dec 2026).
	internal func reveal() {
		guard !isRevealed else { return }
		isRevealed = true
		withoutActions {
			for page in outgoingPages { page.isRevealed = true }
			for page in incomingPages { page.isRevealed = true }
			for layer in outgoingLayers { layer.isRevealed = true }
			for layer in incomingLayers { layer.mover.isRevealed = true }
			outgoing.isRevealed = true
			incoming.isRevealed = true
		}
	}

	/// The transition's own cards go, in the update that shows the page card's own parts again
	/// (`MainSpaceTransitionOverlay`): an empty page coming in is drawn by the window from then on.
	/// Left until the transition ended and faded out, the card, see-through as the empty state is,
	/// lay over the window's own for a few frames and the two darkened the card twice (3 Dec 2026).
	internal func dropOwnCards() {
		withoutActions {
			for card in [outgoing, incoming] where !card.isHidden {
				card.clear()
				card.isHidden = true
			}
		}
	}
}

/// A real page's view moving with its page area as a card of its own (DEV-1433): its layer takes
/// the transition's transform about the page card's centre, clipped to the card's rounded corners
/// by a mask, with the card's ground under the page, its hairline drawn opaque over it and a dim
/// over all. Nothing of the view's frame or its place in the window changes; `restore()` puts its
/// layer back as it was.
///
/// The mask, not the layer's own corner radius: AppKit sets a page host's layer's corners and
/// clipping back as it lays the window out, and a page went with square corners (3 Dec 2026).
@MainActor
internal final class MainPageMover {
	private static let playKey: String = "spaceTransition"

	private weak var view: NSView?

	/// The page card's ground under the page, which moves with it.
	private let ground: CALayer

	/// The card's hairline, opaque (`MainSpaceTransitionView.hairline(appearance:)`).
	private let hairline: CALayer
	private let dim: CALayer
	private let mask: CAShapeLayer

	/// The layer's mask before the transition, given back on `restore()`.
	private let previousMask: CALayer?

	/// The page card's centre from the point the layer's transform turns about, its anchor, in
	/// the layer's superlayer.
	internal let about: CGPoint

	/// How far what's around the view scales it in the window: a page behind a Peek is drawn
	/// receded, and its layer moves in that scale (DEV-1536).
	private let ancestorScale: CGFloat

	/// For a page coming in behind a Peek: how far back it is, and its pane's centre from the
	/// layer's anchor, as `about`.
	private let recession: (scale: CGFloat, about: CGPoint)?

	/// What a Peek's layer carries under its card (`Backdrop`), and its own dim.
	private let backdrop: CALayer?
	private let backdropDim: CALayer = .init()

	/// What stands around the page behind a Peek, drawn under the Peek's card in its layer, so it
	/// moves with it and never covers it (DEV-1536).
	internal struct Backdrop {
		/// The receded pane, in the window.
		internal var frame: CGRect
		internal var header: CGImage?
		internal var headerHeight: CGFloat
		internal var hairline: CGColor?
		internal var cornerRadius: CGFloat
	}

	/// - Parameters:
	///   - centre: The page card's centre, in the window.
	///   - ground: A picture of the page card's ground at the view's size, drawn under the page.
	///   - hairline: The card's hairline colour, opaque.
	///   - shade: For content that isn't a page, such as a Peek's layer (DEV-1529): the part of
	///     the view that darkens, with its corners; nothing clips it. Nil for a page, clipped to its
	///     card's corners and darkened whole.
	internal init?(
		_ view: NSView,
		centre: CGPoint,
		ground image: CGImage? = nil,
		hairline colour: CGColor? = nil,
		shade: (rect: CGRect, cornerRadius: CGFloat)? = nil,
		recession: (scale: CGFloat, centre: CGPoint)? = nil,
		backdrop: Backdrop? = nil
	) {
		guard let layer = view.layer, let superview = view.superview else { return nil }
		self.view = view
		self.ground = .init()
		self.hairline = .init()
		self.dim = .init()
		self.mask = .init()
		self.previousMask = layer.mask
		func fromAnchor(_ point: CGPoint) -> CGPoint {
			let inSuperview: CGPoint = superview.convert(point, from: nil)
			let inSuperlayer: CGPoint = superview.layer == nil ? inSuperview : superview.convertToLayer(inSuperview)
			return .init(x: inSuperlayer.x - layer.position.x, y: inSuperlayer.y - layer.position.y)
		}
		self.about = fromAnchor(centre)
		let unit: CGFloat = superview.convert(CGRect(x: 0, y: 0, width: 1_000, height: 1_000), to: nil).width / 1_000
		self.ancestorScale = unit > 0 ? unit : 1
		self.recession = recession.map { ($0.scale, fromAnchor($0.centre)) }
		self.backdrop = backdrop.map { Self.layer(for: $0, in: view) }
		if let image {
			ground.contents = image
			ground.contentsGravity = .resize
			ground.zPosition = -10_000
			ground.frame = layer.bounds
			layer.insertSublayer(ground, at: 0)
		}
		if let colour {
			hairline.borderColor = colour
			hairline.borderWidth = BrowserMetrics.PageCard.borderWidth
			hairline.cornerRadius = BrowserMetrics.PageCard.cornerRadius
			hairline.cornerCurve = .continuous
			hairline.zPosition = 9_999
			hairline.frame = layer.bounds
			hairline.isHidden = true
			layer.addSublayer(hairline)
		}
		dim.backgroundColor = .black
		dim.opacity = 0
		dim.zPosition = 10_000
		dim.frame = layer.bounds
		if let shade {
			dim.frame = view.convertToLayer(shade.rect)
			dim.cornerRadius = shade.cornerRadius
			dim.cornerCurve = .continuous
		}
		layer.addSublayer(dim)
		if let backdrop = self.backdrop {
			backdropDim.backgroundColor = .black
			backdropDim.opacity = 0
			backdropDim.frame = backdrop.bounds
			backdrop.addSublayer(backdropDim)
			backdrop.isHidden = true
			layer.insertSublayer(backdrop, at: 0)
		}
		guard shade == nil else { return }
		mask.path = CGPath(
			roundedRect: layer.bounds,
			cornerWidth: BrowserMetrics.PageCard.cornerRadius,
			cornerHeight: BrowserMetrics.PageCard.cornerRadius,
			transform: nil
		)
		mask.frame = layer.bounds
		layer.mask = mask
	}

	private static func layer(
		for backdrop: Backdrop,
		in view: NSView
	) -> CALayer {
		let container = CALayer()
		container.zPosition = -10_000
		container.frame = view.convertToLayer(view.convert(backdrop.frame, from: nil))
		let bounds = container.bounds

		// The top edge is the layer's far one unless its view's geometry is flipped.
		let topIsMinimum: Bool = view.isFlipped
		if let image = backdrop.header, backdrop.headerHeight > 0 {
			let clip = CALayer()
			clip.frame = .init(
				x: 0,
				y: topIsMinimum ? 0 : bounds.height - backdrop.headerHeight,
				width: bounds.width,
				height: backdrop.headerHeight
			)
			clip.masksToBounds = true
			clip.cornerRadius = backdrop.cornerRadius
			clip.cornerCurve = .continuous
			clip.maskedCorners = topIsMinimum
			? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
			: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
			let header = CALayer()
			header.contents = image
			header.contentsGravity = .resize
			header.frame = clip.bounds
			BrowserSurfaceRecession.blur(header, radius: BrowserMetrics.Peek.backgroundBlurRadius)
			clip.addSublayer(header)
			container.addSublayer(clip)
		}
		if let colour = backdrop.hairline {
			let hairline = CALayer()
			hairline.frame = bounds
			hairline.borderColor = colour
			hairline.borderWidth = BrowserMetrics.PageCard.borderWidth
			hairline.cornerRadius = backdrop.cornerRadius
			hairline.cornerCurve = .continuous
			container.addSublayer(hairline)
		}
		return container
	}

	/// Takes away what the layer carries under its card (`Backdrop`).
	internal func dropBackdrop() {
		backdrop?.removeFromSuperlayer()
	}

	/// The page's view, while it's there.
	internal var movingView: NSView? { view }

	/// Whether the card's hairline shows: once the page card's own has hidden.
	internal var isRevealed: Bool {
		get { !hairline.isHidden }
		set {
			hairline.isHidden = !newValue || hairline.superlayer == nil
			backdrop?.isHidden = !newValue
		}
	}

	/// The layer clipping the page to the card's rounded corners while it moves.
	internal var cardMask: CALayer { mask }

	/// Where the view is, in `space`, as it rests.
	internal func frame(in space: NSView) -> CGRect? {
		view.map { $0.convert($0.bounds, to: space) }
	}

	internal func place(_ card: SpaceTransitionCard) {
		guard let layer = view?.layer else { return }
		layer.removeAnimation(forKey: Self.playKey)
		dim.removeAnimation(forKey: Self.playKey)
		backdropDim.removeAnimation(forKey: Self.playKey)
		layer.transform = transform(for: card)
		dim.opacity = Float(card.dim)
		backdropDim.opacity = Float(card.dim)
	}

	/// Where the page area stands, for this layer: in its ancestors' scale, and behind its Peek.
	private func transform(for card: SpaceTransitionCard) -> CATransform3D {
		var card = card
		card.translation /= ancestorScale
		let moved: CATransform3D = card.transform(about: about)
		guard let recession else { return moved }
		let receded: CATransform3D = SpaceTransitionCard(translation: 0, scale: recession.scale, dim: 0)
			.transform(about: recession.about)
		return CATransform3DConcat(receded, moved)
	}

	internal func play(
		_ cards: [SpaceTransitionCard],
		duration: TimeInterval
	) {
		guard let layer = view?.layer, let last = cards.last else { return }
		let move = CAKeyframeAnimation(keyPath: "transform")
		move.values = cards.map { NSValue(caTransform3D: transform(for: $0)) }
		let dimming = CAKeyframeAnimation(keyPath: "opacity")
		dimming.values = cards.map { Float($0.dim) }
		for animation in [move, dimming] {
			animation.calculationMode = .linear
			animation.duration = duration
			animation.fillMode = .both
			animation.isRemovedOnCompletion = false
		}
		place(last)
		layer.add(move, forKey: Self.playKey)
		dim.add(dimming, forKey: Self.playKey)
		if backdrop != nil { backdropDim.add(dimming, forKey: Self.playKey) }
	}

	internal func restore() {
		ground.removeFromSuperlayer()
		hairline.removeFromSuperlayer()
		dim.removeFromSuperlayer()
		backdrop?.removeFromSuperlayer()
		guard let layer = view?.layer else { return }
		layer.removeAnimation(forKey: Self.playKey)
		layer.transform = CATransform3DIdentity
		if layer.mask === mask { layer.mask = previousMask }
	}
}

/// A page area of the transition's own, as wide as the transition's view: a page card in SwiftUI
/// (a blank ground, or the space's empty page, see-through as the window draws it), its hairline
/// drawn opaque over it, and a dim over all. It moves by its layer's
/// `sublayerTransform`, about the page card's centre, so nothing in it is laid out again on a
/// frame, as the sidebar's slid layers move (`SidebarSlidLayerView`).
internal final class MainSpaceTransitionCardView: NSView {
	private static let playKey: String = "spaceTransition"

	private let host: NSHostingView<AnyView>
	private let hairlineView: MainLayerHostingView
	private let dimView: MainLayerHostingView

	/// The page card's centre, in this view's layer.
	private var centre: CGPoint = .zero

	/// What it was last prepared to show, and whether it draws the page card's ground itself.
	internal private(set) var content: MainSpaceTransitionCardContent?

	/// The panes' pictures it shows over its content (DEV-1529).
	internal private(set) var pictures: [MainPanePicture] = []
	internal private(set) var drawsGround: Bool = false

	/// Whether its hairline, the page card's around all of it, shows.
	internal var drawsOneHairline: Bool { !hairlineView.isHidden }

	internal override init(frame: NSRect) {
		self.host = .init(rootView: AnyView(EmptyView()))
		self.hairlineView = .init()
		self.dimView = .init()
		super.init(frame: frame)
		wantsLayer = true
		host.sizingOptions = []
		host.safeAreaRegions = []
		addSubview(host)
		addSubview(hairlineView)
		addSubview(dimView)
		hairlineView.hostedLayer.borderWidth = BrowserMetrics.PageCard.borderWidth
		hairlineView.hostedLayer.cornerCurve = .continuous
		hairlineView.hostedLayer.cornerRadius = BrowserMetrics.PageCard.cornerRadius
		dimView.hostedLayer.backgroundColor = .black
		dimView.hostedLayer.opacity = 0
		dimView.hostedLayer.cornerCurve = .continuous
		dimView.hostedLayer.cornerRadius = BrowserMetrics.PageCard.cornerRadius
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }

	/// Whether it shows: once the page card's own parts have hidden, so the card isn't drawn
	/// twice.
	internal var isRevealed: Bool {
		get { layer?.opacity != 0 }
		set { layer?.opacity = newValue ? 1 : 0 }
	}

	/// The hairline's colour, opaque.
	internal var hairlineColour: CGColor? { hairlineView.hostedLayer.borderColor }

	/// - Parameters:
	///   - hairline: The card's hairline colour, opaque.
	///   - appearance: The card's space's appearance, when it isn't the selected one's, which the
	///     window's environment already has.
	internal func prepare(
		in rect: CGRect,
		content: MainSpaceTransitionCardContent,
		hairline: CGColor?,
		appearance: AppearanceOverride? = nil,
		drawsGround: Bool = false,
		pictures: [MainPanePicture] = [],
		drawsContent: Bool = true,
		recedingPanes: [CGRect] = [],
		environment: EnvironmentValues
	) {
		uncovered = []
		host.layer?.mask = nil
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		layer?.sublayerTransform = CATransform3DIdentity
		for child in [host, hairlineView, dimView] as [NSView] where child.frame != rect {
			child.frame = rect
		}
		hairlineView.hostedLayer.borderColor = hairline
		hairlineView.isHidden = hairline == nil || !content.hasOneHairline || !drawsContent
		self.content = content
		self.pictures = pictures

		// Only pictures over the real pages, which dim themselves: the dim covers the pictures alone.
		dimView.hostedLayer.mask = drawsContent ? nil : Self.dimMask(for: pictures, in: rect)
		self.drawsGround = drawsGround
		centre = convertToLayer(.init(x: rect.midX, y: rect.midY))
		host.rootView = AnyView(
			ZStack(alignment: .topLeading) {
				if drawsContent {
					MainSpaceTransitionCard(content: content, drawsGround: drawsGround, recedingPanes: recedingPanes)
				}
				MainPanePicturesView(pictures: pictures)
			}
				.spaceAppearance(appearance)

				// Drawn as at rest: what hides while the page area moves is this card's to show.
				.environment(\.browserPageAreaMotion, nil)
				.transformEnvironment(\.self) { $0 = environment }
		)
		host.layoutSubtreeIfNeeded()
	}

	internal func place(_ card: SpaceTransitionCard) {
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		layer?.sublayerTransform = card.transform(about: pivot)
		dimView.hostedLayer.opacity = Float(card.dim)
	}

	internal func play(
		_ cards: [SpaceTransitionCard],
		duration: TimeInterval
	) {
		guard let layer, let last = cards.last else { return }
		let pivot: CGPoint = pivot
		let move = CAKeyframeAnimation(keyPath: "sublayerTransform")
		move.values = cards.map { NSValue(caTransform3D: $0.transform(about: pivot)) }
		let dim = CAKeyframeAnimation(keyPath: "opacity")
		dim.values = cards.map { Float($0.dim) }
		for animation in [move, dim] {
			animation.calculationMode = .linear
			animation.duration = duration
			animation.fillMode = .both
			animation.isRemovedOnCompletion = false
		}
		place(last)
		layer.add(move, forKey: Self.playKey)
		dimView.hostedLayer.add(dim, forKey: Self.playKey)
	}

	/// The parts of the card that a page behind a Peek has taken (DEV-1536), from its top-left.
	private var uncovered: [CGRect] = []

	/// Draws nothing of its own at `rect`, from the card's top-left, from here on.
	internal func uncover(_ rect: CGRect) {
		uncovered.append(rect)
		guard let layer = host.layer else { return }
		let path = CGMutablePath()

		// Past the card's edges, for the shadows of the cards in it.
		path.addRect(layer.bounds.insetBy(dx: -100, dy: -100))
		for rect in uncovered {
			let inHost = host.isFlipped
			? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height)
			path.addRect(host.convertToLayer(inHost))
		}
		let mask = CAShapeLayer()
		mask.frame = layer.bounds
		mask.path = path
		mask.fillRule = .evenOdd
		layer.mask = mask
	}

	/// Lets the SwiftUI content go, so nothing draws at rest.
	internal func clear() {
		uncovered = []
		host.layer?.mask = nil
		layer?.removeAnimation(forKey: Self.playKey)
		dimView.hostedLayer.removeAnimation(forKey: Self.playKey)
		host.rootView = AnyView(EmptyView())
		pictures = []
	}

	/// The pictures' parts of a card at `rect`, in its dim's layer, which isn't flipped.
	private static func dimMask(
		for pictures: [MainPanePicture],
		in rect: CGRect
	) -> CALayer {
		let path = CGMutablePath()
		for picture in pictures {
			let part = picture.page == nil ? picture.headerFrame : picture.frame
			path.addRect(.init(x: part.minX, y: rect.height - part.maxY, width: part.width, height: part.height))
		}
		let mask = CAShapeLayer()
		mask.frame = .init(origin: .zero, size: rect.size)
		mask.path = path
		return mask
	}

	/// The page card's centre from the point a `sublayerTransform` turns about, the layer's anchor.
	private var pivot: CGPoint {
		guard let layer else { return centre }
		let anchor = CGPoint(
			x: layer.bounds.minX + layer.anchorPoint.x * layer.bounds.width,
			y: layer.bounds.minY + layer.anchorPoint.y * layer.bounds.height
		)
		return .init(x: centre.x - anchor.x, y: centre.y - anchor.y)
	}
}

/// A view whose layer is its own, for a layer added by hand: the hairline and the dim.
internal final class MainLayerHostingView: NSView {
	internal let hostedLayer: CALayer

	internal init() {
		self.hostedLayer = .init()
		super.init(frame: .zero)
		layer = hostedLayer
		wantsLayer = true
	}

	@available(*, unavailable)
	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is unavailable")
	}

	internal override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A page area's own content during a transition: a blank page card standing in for a page that
/// can't move yet, or what an empty page or a placeholder shows, in the card's rounded shape.
///
/// An empty page and a placeholder bring no ground of their own: their card is see-through at
/// rest, and while the page area moves the page card's place keeps that ground
/// (`browserPageCard()`), so a ground here would lie over it and darken the card twice (3 Dec
/// 2026). An empty page with a background of its own still draws it. With no place under it, as
/// after a Split View, whose panes leave none (DEV-1537), it draws the card as the window does at
/// rest, ground and all (`drawsGround`).
private struct MainSpaceTransitionCard: View {
	let content: MainSpaceTransitionCardContent
	let drawsGround: Bool

	/// The panes that come in behind a Peek (DEV-1536), from the card's top-left.
	let recedingPanes: [CGRect]

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: BrowserMetrics.PageCard.cornerRadius, style: .continuous)
		switch content {
		case .page:
			BrowserPageGround()
				.browserPageCard()
				.recededPane(!recedingPanes.isEmpty)

		case .emptyPage:
			if drawsGround {
				ZStack {
					BrowserPageGround()
					BrowserEmptyPage()
				}
				.browserPageCard()
			} else {
				BrowserEmptyPage()
					.clipShape(shape)
			}

		case let .placeholder(tab):
			if drawsGround {
				ZStack {
					BrowserPageGround()
					MainSpaceTransitionPlaceholder(tab: tab)
				}
				.browserPageCard()
			} else {
				MainSpaceTransitionPlaceholder(tab: tab)
					.clipShape(shape)
			}

		case .panes:
			Color.clear

		case let .split(cards):
			// Each pane a blank card of its own, where the window puts it (DEV-1537).
			GeometryReader { geometry in
				ZStack(alignment: .topLeading) {
					ForEach(Array(cards.frames(in: geometry.size).enumerated()), id: \.offset) { _, frame in
						BrowserPageGround()
							.browserPageCard()
							.recededPane(recedingPanes.contains(frame))
							.frame(width: frame.width, height: frame.height)
							.offset(x: frame.minX, y: frame.minY)
					}
				}
			}
		}
	}
}

/// A tab's placeholder, as the window draws it (`ViewerItemView`).
private struct MainSpaceTransitionPlaceholder: View {
	let tab: BrowserCore.Tab.ID

	@Environment(\.browserTabPlaceholder)
	private var placeholder

	var body: some View {
		placeholder?.content(tab)
	}
}

extension View {
	/// A pane of the transition's own as it stands behind a Peek (DEV-1536): scaled back, blurred
	/// and dimmed as the window draws it (`browserRecedesBehindPeek(paneID:tabID:)`).
	internal func recededPane(_ isReceded: Bool) -> some View {
		self
			.blur(radius: isReceded ? BrowserMetrics.Peek.backgroundBlurRadius : 0)
			.visualEffect { [isReceded] effect, geometry in
				effect.scaleEffect(isReceded ? BrowserMetrics.Peek.backgroundScale(in: geometry.size) : 1)
			}
			.opacity(isReceded ? BrowserMetrics.Peek.backgroundOpacity : 1)
	}
}

// MARK: - SwiftUI

/// Over the page card while a space transition is on: the transition's own cards, and nothing at
/// rest. It takes clicks only while the page area moves, so none reaches a moving page.
internal struct MainSpaceTransitionOverlay: View {
	internal let transition: MainSpaceTransition

	@Environment(\.browserPageAreaMotion)
	private var motion

	internal var body: some View {
		MainSpaceTransitionLayers(transition: transition, isMoving: motion?.isMoving ?? transition.isActive)
			.padding(-BrowserMetrics.PageCard.inset)
			.clipped()
			.allowsHitTesting(transition.isActive)
			.accessibilityHidden(true)
	}
}

private struct MainSpaceTransitionLayers: NSViewRepresentable {
	let transition: MainSpaceTransition

	/// Whether the page card hides its own parts, which the transition's cards stand in for.
	let isMoving: Bool

	func makeCoordinator() -> MainSpaceTransition { transition }

	func makeNSView(context: Context) -> MainSpaceTransitionView {
		let view = MainSpaceTransitionView()
		transition.view = view
		return view
	}

	func updateNSView(
		_ view: MainSpaceTransitionView,
		context: Context
	) {
		view.environment = context.environment
		transition.pagePictures = context.environment.browserPagePictures
		if transition.view !== view { transition.view = view }

		// The page card hides its own parts, or shows them again, in this same update.
		if isMoving { view.reveal() } else { view.dropOwnCards() }
	}

	/// Taken away mid-transition, as turning the style to Instant does: every page goes back first.
	static func dismantleNSView(
		_ view: MainSpaceTransitionView,
		coordinator transition: MainSpaceTransition
	) {
		view.end()
		if transition.view === view { transition.view = nil }
	}
}

#if DEBUG
/// What the space transitions moved, for the overnight smoke (DEV-1433): a debug build's record,
/// read by AppFeature's `SpaceTransitionSmoke`.
@MainActor
public enum MainSpaceTransitionProbe {
	public struct Record: Equatable, Sendable {
		public var style: SpaceTransitionStyle
		public var from: UUID
		public var to: UUID

		/// The page card's size, and each page view that moved as the page area leaving, in the
		/// card's coordinates: the page, or each Split View pane.
		public var cardSize: CGSize
		public var outgoingPages: [CGRect]

		/// Whether the stage's page moved in before the transition ended.
		public var incomingDrawn: Bool

		/// Frames moved under the fingers, and landings handed to the render server.
		public var shownFrames: Int
		public var landings: Int

		/// The layers other than pages that moved with the page area leaving: the Peek in a tab's
		/// content (DEV-1529).
		public var outgoingLayers: Int

		/// Where the track came to rest, and whether the live page took over.
		public var landedOn: UUID?
		public var ended: Bool
	}

	public private(set) static var records: [Record] = []

	internal static func began(
		style: SpaceTransitionStyle,
		from: UUID,
		to: UUID,
		cardSize: CGSize,
		pages: [CGRect]
	) {
		records.append(.init(
			style: style,
			from: from,
			to: to,
			cardSize: cardSize,
			outgoingPages: pages,
			incomingDrawn: false,
			shownFrames: 0,
			landings: 0,
			outgoingLayers: 0,
			landedOn: nil,
			ended: false
		))
	}

	internal static func update(_ change: (inout Record) -> Void) {
		guard !records.isEmpty else { return }
		change(&records[records.count - 1])
	}
}
#endif
