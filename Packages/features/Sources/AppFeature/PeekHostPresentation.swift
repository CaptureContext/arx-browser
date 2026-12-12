import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
import PeekFeature
import SwiftUI
import _ComposableArchitecture

internal struct PeekHostPresentation: ViewModifier {
	internal let store: StoreOf<AppFeature>
	internal let windowID: UUID
	internal let surface: BrowserSurfaceClient

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@SwiftUI.State
	private var screenPoints: BrowserScreenPointConverter = .init()

	/// The pinch over this window's Peek, which its card and the page behind follow on every
	/// frame without rendering this body (29 Nov 2026).
	@SwiftUI.State
	private var pinch: BrowserPeekPinchMotion = .init()

	/// The page behind's own blur, which the pinch clears as it closes the Peek.
	@SwiftUI.State
	private var blurFader: BrowserSurfaceBlurFader = .init()

	/// Whether the window's page area is moving between spaces, which draws the Peek with its tab
	/// meanwhile (DEV-1433).
	@SwiftUI.State
	private var pageAreaMotion: BrowserPageAreaMotion = .init()

	/// The Peek over the page area as it set out between spaces, the one that moves with it. A
	/// Peek that comes back with the space coming in isn't moved by the page area that left
	/// (DEV-1508).
	@SwiftUI.State
	private var pageAreaFollowerID: UUID?

	/// The window's sidebar while it floats over the page, which a Peek moving with its page goes
	/// under (DEV-1508).
	@SwiftUI.State
	private var floatingSidebar: BrowserFloatingSidebarFrame?

	internal func body(content: Content) -> some View {
		// A Peek parked with another space or tab isn't over this window now (DEV-1426). With Peeks
		// over it, the first is the one over the page (DEV-1534).
		let peek = store.peeks
			.filter { $0.source.windowID == windowID && !$0.isHidden }
			.min { $0.depth < $1.depth }
		let window = windowID == store.main.id ? store.main : store.windows[id: windowID]
		let sourcePaneID = store.littleWindows[id: windowID] != nil
		? windowID : window.flatMap { $0.isPrivate ? nil : $0.viewer.activePaneID }
		content
			.environment(\.browserPeekActions, sourcePaneID == nil ? nil : .init { tabID in
				guard let sourcePaneID else { return }
				store.send(.peekPresentation(.ui(.peekTab(.init(rawValue: tabID), sourceWindowID: windowID, sourcePaneID: sourcePaneID))))
			})

			// Added to what the host suppresses already, such as a page in full screen (DEV-949).
			// A Peek handing its page to its tab lets the pane take it.
			.transformEnvironment(\.suppressedBrowserTabs) { tabs in
				if let peek, !peek.isTemporary, !peek.isYielding { tabs.insert(peek.tab.id) }
			}
			.environment(\.browserSurfaceIsInteractive, peek == nil)
			// A closing card's page behind comes back as the card goes (DEV-1509). The page behind
			// is the Peek's tab, wherever it's shown (DEV-1528): parking the Peek in the same update
			// that shows another tab, the other tab comes in sharp.
			.environment(\.browserRecedingPage, peek.flatMap { peek in
				peek.phase == .releasing || peek.phase == .dismissing
				? nil
				: .init(paneID: peek.source.paneID, tabID: peek.source.tabID)
			})

			// Under a card grown to the tab's page, the page behind comes back at once, covered.
			.environment(\.browserPeekRecedeEndsAtOnce, peek?.handsOver == true)
			.environment(\.browserPeekPinchMotion, pinch)
			.environment(\.browserSurfaceBlurFader, blurFader)
			.environment(\.browserPageAreaMotion, pageAreaMotion)

			// The tab it came from shows the peeked site's favicon in the sidebar (DEV-1224).
			.environment(\.browserPeekedTab, peek?.peekedTab)
			.allowsHitTesting(peek == nil)
			.accessibilityHidden(peek != nil)
			.background { BrowserScreenPointProbe(converter: screenPoints) }
			.overlayPreferenceValue(BrowserPeekPaneBoundsKey.self) { panes in
				GeometryReader { geometry in
					ZStack(alignment: .topLeading) {
						if peek != nil {
							// Clicking anywhere outside the card dismisses it.
							Color.clear
								.contentShape(.rect)
								.onTapGesture { store.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID)))) }
								.accessibilityHidden(true)
						}
						let origin: CGPoint = geometry.frame(in: .global).origin
						ForEach(store.scope(state: \.peeks, action: \.peeks)) { child in
							if child.source.windowID == windowID {
								peekCard(child, panes: panes, in: geometry, origin: origin)
							}
						}
					}
					.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
					.modifier(PeekFollowsPageArea(motion: pageAreaMotion))

					// How many Peeks over one another the pane has room for (DEV-1534), measured
					// from where the first card is, or would be.
					.onChange(of: room(panes: panes, in: geometry), initial: true) { _, depth in
						store.send(.peekPresentation(.ui(.peekRoomChanged(windowID: windowID, depth: depth))))
					}
				}
			}
			.onPreferenceChange(BrowserFloatingSidebarFrameKey.self) { floatingSidebar = $0 }
			.onChange(of: pageAreaMotion.isMoving) { _, isMoving in
				// Only the Peek in front as the page area sets out moves with it.
				// With the Peeks over it (DEV-1534).
				if isMoving { pageAreaFollowerID = store.peeks.first { $0.source.windowID == windowID && !$0.isHidden }?.stackID }
			}
			.onAppear {
				pinch.didStep = { [blurFader, pinch, store] scale in
					// A pinch over a Peek over a Peek leaves the page behind them as it is (DEV-1534).
					guard pinch.ownerID.flatMap({ store.peeks[id: $0]?.depth }) ?? 1 == 1 else { return }
					blurFader.fraction = BrowserPeekPinch.underlay(scale: scale).blurFraction
				}
			}
			.onChange(of: store.peeks.ids.elements) { _, ids in settlePinch(keeping: ids) }
	}

	/// A Peek's card in its place over the window, as it moves with its page area and closes.
	private func peekCard(
		_ child: StoreOf<PeekFeature>,
		panes: [UUID: BrowserPeekPaneAnchors],
		in geometry: GeometryProxy,
		origin: CGPoint
	) -> some View {
		// Parked, a Peek over the tab the space coming in shows comes in with its page, over the
		// stage, before the hand-off (DEV-1517).
		let isArriving: Bool = child.state.arrives(with: pageAreaMotion.arrival)
		let follower = PeekPageAreaFollowing.follower(
			for: child.state,
			leaving: pageAreaFollowerID,
			arrival: pageAreaMotion.arrival
		)

		// Each card over its own pane, parked or not: one framed by the Peek in front, or by the
		// window, moved and grew from there when it came back (DEV-1508). One coming in is over the
		// page card, where the page coming in is.
		let card = isArriving
		? arrivingFrame(in: geometry, origin: origin) ?? cardFrame(for: child.state, panes: panes, in: geometry)
		: cardFrame(for: child.state, panes: panes, in: geometry)
		let anchor = anchor(for: child.state, card: card, in: geometry.size)

		// Positioned rather than offset: the reveal scales the whole positioned view, so its anchor
		// is measured in the overlay, where the click is.
		return PeekCard(
			store: child,
			surface: surface,
			motion: pinch,
			card: card,
			expanded: expandedFrame(for: child.state, panes: panes, in: geometry),

			// The find bar's Previous and Next name the keys bound to them (DEV-1297).
			shortcuts: store.settings.keyboardShortcuts,
			isCovered: child.isCovered,
			isArriving: isArriving
		)

		// A local page in the card has the developer header the pane would draw (DEV-1535).
		.environment(\.browserShowsDeveloperHeaders, showsDeveloperHeaders)

		// With its page area between spaces: the one leaving, or the one coming in, clipped where
		// the pages are and under a floating sidebar (DEV-1508, DEV-1517).
		.followsPageAreaMotion(follower, origin: origin, under: floatingSidebar)

		// Closed, it goes where it is, with its page, before its tab is freed (DEV-1509); then
		// nothing is left to animate out.
		.browserPeekDismissal(isDismissed: child.isDismissed, anchor: anchor, reduceMotion: reduceMotion)
		.transition(.browserPeekReveal(
			anchor: child.isDismissed ? nil : anchor,
			reduceMotion: reduceMotion
		))
	}

	/// The pinch goes back to rest once its Peek has gone: at once when another Peek takes the
	/// window, and after the close otherwise, so a closing card doesn't jump back to its size.
	private func settlePinch(keeping ids: [UUID]) {
		guard let owner = pinch.ownerID, !ids.contains(owner) else { return }

		if ids.contains(where: { store.peeks[id: $0].map { $0.source.windowID == windowID && !$0.isHidden } == true }) {
			pinch.reset()
			return
		}
		Task { @MainActor [pinch] in
			try? await Task.sleep(for: PeekPinchFlags.resetDelay)
			pinch.reset(owner: owner)
		}
	}

	/// Over the page card, where the page of the space coming in is drawn, for the Peek coming in
	/// with it (DEV-1517).
	private func arrivingFrame(
		in geometry: GeometryProxy,
		origin: CGPoint
	) -> CGRect? {
		guard let page = pageAreaMotion.cardFrame else { return nil }
		return BrowserMetrics.Peek.frame(inPane: page.offsetBy(dx: -origin.x, dy: -origin.y))
	}

	/// Over the pane the Peek came from, so the sidebar and other split panes stay visible.
	/// Little Arx has no viewer panes and keeps the window-inset card. A Peek over a Peek is inset
	/// from that Peek's page by the same rule (DEV-1534).
	private func cardFrame(
		for peek: PeekFeature.State?,
		panes: [UUID: BrowserPeekPaneAnchors],
		in geometry: GeometryProxy
	) -> CGRect {
		var card: CGRect = firstCardFrame(for: peek, panes: panes, in: geometry)
		for _ in 1 ..< max(1, peek?.depth ?? 1) {
			card = BrowserMetrics.Peek.nestedFrame(over: card)
		}
		return card
	}

	/// How many Peeks the window's pane has room for over one another (DEV-1534): over the pane
	/// the window's Peek is over, or its active pane.
	private func room(
		panes: [UUID: BrowserPeekPaneAnchors],
		in geometry: GeometryProxy
	) -> Int {
		let peek = store.peeks.first { $0.source.windowID == windowID && !$0.isHidden }
		let window = windowID == store.main.id ? store.main : store.windows[id: windowID]
		let paneID: UUID? = peek?.source.paneID ?? window?.viewer.activePaneID
		let anchor = paneID.flatMap { panes[$0]?.pane }
		let card: CGRect = anchor.map { BrowserMetrics.Peek.frame(inPane: geometry[$0]) }
		?? firstCardFrame(for: nil, panes: panes, in: geometry)
		return BrowserMetrics.Peek.depth(fittingFirstCard: card)
	}

	/// The first card's frame, over the page.
	private func firstCardFrame(
		for peek: PeekFeature.State?,
		panes: [UUID: BrowserPeekPaneAnchors],
		in geometry: GeometryProxy
	) -> CGRect {
		if let anchor = peek.flatMap({ panes[$0.source.paneID]?.pane }) {
			return BrowserMetrics.Peek.frame(inPane: geometry[anchor])
		}

		let inset = BrowserMetrics.Peek.inset(in: geometry.size)
		return CGRect(
			x: inset.width,
			y: inset.height,
			width: max(0, geometry.size.width - 2 * inset.width),
			height: max(0, geometry.size.height - 2 * inset.height)
		)
	}

	/// Developer mode and its header preference, for the developer header over a local page in a
	/// Peek (DEV-1535).
	private var showsDeveloperHeaders: Bool {
		store.settings.general.developerModeEnabled && store.settings.general.developerHeaderEnabled
	}

	/// Where the card's page fills what the Peek is over, as the tab it becomes does: the pane's
	/// page, below the header the pane will draw over the Peek's page as a tab (a split pane's),
	/// or the whole of a Little Arx window. A local page brings its developer header in the card,
	/// so it fills the pane, header and all, and the header stays where it is (DEV-1535).
	private func expandedFrame(
		for peek: PeekFeature.State?,
		panes: [UUID: BrowserPeekPaneAnchors],
		in geometry: GeometryProxy
	) -> CGRect {
		let anchors = peek.flatMap { panes[$0.source.paneID] }
		let url: URL? = peek.map { $0.viewer.navigation.url ?? $0.tab.restoration.url }
		let pane = anchors.flatMap { anchors in
			anchors.pane.map { anchors.page(inPane: geometry[$0], showing: url, headerInCard: showsDeveloperHeaders) }
		}
		return BrowserMetrics.Peek.expandedFrame(inPane: pane ?? CGRect(origin: .zero, size: geometry.size))
	}

	/// The clicked link in the overlay's unit space, kept on the card so a link in the
	/// pane's margin grows the card from its nearest edge. A promotion keeps the page where it is.
	private func anchor(
		for peek: PeekFeature.State,
		card: CGRect,
		in size: CGSize
	) -> UnitPoint? {
		if case .promote = store.peekTransitions[peek.id] { return nil }

		// Nor does a card that handed its page to its tab: it goes where it is.
		if peek.handsOver || peek.isYielding { return nil }
		guard
			size.width > 0, size.height > 0, !card.isEmpty,
			let origin = peek.origin,
			let point = screenPoints.localPoint(fromScreen: origin)
		else { return nil }

		return UnitPoint(
			x: min(max(point.x, card.minX), card.maxX) / size.width,
			y: min(max(point.y, card.minY), card.maxY) / size.height
		)
	}
}

/// A Peek's card in its place, following a trackpad pinch over it (DEV-1425): fingers apart
/// grow it toward `expanded` and open it as a tab, fingers together shrink and fade it and close
/// it, each behind its own feature flag.
///
/// The pinch is one transition (29 Nov 2026). Its motion, the fingers' scale, moves the card's
/// frame, corners, buttons, scale and fade and the page behind it in leaf modifiers, on every
/// frame, without rendering this body. Apart, the card and its page grow with the fingers to the
/// tab's page, laid out again at each size (Max, 29 Nov: the page ends at the tab's size, so a
/// scale would jump); let go, the card settles there and the tab takes the page from under it,
/// at the same size, with nothing animating. Together, the card only scales: the page is going.
internal struct PeekCard: View {
	private let store: StoreOf<PeekFeature>
	private let surface: BrowserSurfaceClient
	private let motion: BrowserPeekPinchMotion
	private let card: CGRect
	private let expanded: CGRect
	private let shortcuts: [ShortcutBinding]

	/// Parked, and coming in with its page over the stage (DEV-1517): drawn, but not in front yet.
	private let isArriving: Bool

	/// Another Peek is open over this one (DEV-1534): it recedes, and nothing reaches it.
	private let isCovered: Bool

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(
		store: StoreOf<PeekFeature>,
		surface: BrowserSurfaceClient,
		motion: BrowserPeekPinchMotion,
		card: CGRect,
		expanded: CGRect,
		shortcuts: [ShortcutBinding],
		isCovered: Bool = false,
		isArriving: Bool = false
	) {
		self.store = store
		self.surface = surface
		self.motion = motion
		self.card = card
		self.expanded = expanded
		self.shortcuts = shortcuts
		self.isArriving = isArriving
		self.isCovered = isCovered
	}

	internal var body: some View {
		let _ = RenderTrace.body("PeekCard")

		// Reduce Motion: the pinch still opens or closes the Peek, and the card stays its size.
		// Another Peek's pinch, as one closing as this one opens, doesn't move this card.
		let isOwner: Bool = motion.ownerID == nil || motion.ownerID == store.id
		let geometry = BrowserPeekCardGeometry(
			motion: isOwner ? motion : nil,
			cardPage: Self.page(of: card),
			expandedPage: Self.page(of: expanded),
			isHandingOver: store.isYielding,
			reduceMotion: reduceMotion
		)

		// The frame follows the pinch in `browserPeekCardFrame`, a leaf: apart, it lays the card
		// and its page out again on every frame, and renders nothing here.
		self.card(in: card)
			.browserPeekCardScale()
			.background {
				BrowserPeekPinchTracker(
					peekID: store.id,
					motion: motion,
					isEnabled: store.phase == .idle && !store.isHidden,
					allows: { PeekPinchFlags.allowed() },
					ended: pinchEnded
				)
			}
			.browserPeekCardFrame()

			// Under a Peek over it, as the page behind the first Peek (DEV-1534).
			.browserPeekCovered(isCovered, reduceMotion: reduceMotion)
			.environment(\.browserPeekCardGeometry, geometry)
			.environment(\.browserSurfaceIsInteractive, !isCovered)
			.environment(\.browserShortcuts, shortcuts)

			// A close the page refused, or a promotion that failed, leaves the Peek open.
			.onChange(of: store.phase) { _, phase in
				if phase == .idle, motion.ownerID == store.id { motion.settle(to: 1) }
			}

			// Parked and back, the card goes and comes with its tab's page, at once, frame and
			// all: never sliding or growing from where it stood over another tab (DEV-1508).
			.transaction(value: store.isHidden) { $0.animation = nil }
			.transaction(value: isArriving) { $0.animation = nil }

			// Coming in, it isn't in front yet: nothing reaches it until the window shows its tab.
			// Covered, the Peek over it takes everything (DEV-1534).
			.allowsHitTesting(!isArriving && !isCovered)
	}

	/// The card's page: its frame without the buttons beside it.
	private static func page(of frame: CGRect) -> CGRect {
		BrowserMetrics.Peek.page(inCard: frame)
	}

	/// The card, or nothing while the Peek is parked with another space or tab (DEV-1426). It goes
	/// and comes at once, with the space's page: only opening and closing a Peek animate. Coming
	/// back with its space's page, it's drawn from the start of the transition, and is the same
	/// view when the window shows its tab again, so its page stays in the window (DEV-1517).
	@ViewBuilder
	private func card(in frame: CGRect) -> some View {
		ZStack {
			if !store.isHidden || isArriving {
				PeekView(
					store: store,
					surface: surface,
					loadingLineSitsAbove: frame.minY >= BrowserMetrics.PageCard.inset
				)
				.transition(.identity)
			}
		}
		.transaction(value: store.isHidden) { $0.animation = nil }
	}

	private func pinchEnded(
		_ outcome: BrowserPeekPinch.Outcome,
		velocity: CGFloat
	) {
		switch outcome {
		case .expand:
			// The tab is made now; the card hands it its page once it has grown to its size.
			// Reduce Motion keeps the card its size, so its page goes as the button sends it.
			guard !reduceMotion else {
				store.send(.ui(.promote(.tab)))
				return
			}
			store.send(.ui(.expand))

			// A promotion refused at once leaves the Peek as it was.
			guard store.phase == .promoting else {
				motion.settle(to: 1, velocity: velocity)
				return
			}

			// Only a card handing its page over waits for itself; over Little Arx the Peek goes
			// as soon as its tab is ready.
			let target: CGFloat = BrowserMetrics.Peek.Pinch.fullExpansionScale
			guard store.handsOver else {
				motion.settle(to: target, velocity: velocity)
				return
			}
			motion.settle(to: target, velocity: velocity) { [store] in
				store.send(.ui(.expanded))
			}

		case .dismiss:
			// Left where the fingers let go; closing takes it from there.
			store.send(.ui(.close))

		case .springBack:
			motion.settle(to: 1, velocity: velocity)
		}
	}
}

/// Peek's two pinch feature flags (DEV-1425), read as a pinch begins, so Settings turns them on
/// and off without a relaunch.
internal enum PeekPinchFlags {
	/// How long a closed Peek's pinch keeps its scale: its card's close.
	internal static let resetDelay: Duration = .milliseconds(400)

	internal static func allowed(
		environment: [String: String] = ProcessInfo.processInfo.environment,
		defaults: UserDefaults = .standard
	) -> (expand: Bool, dismiss: Bool) {
		(
			expand: FeatureFlag.peekPinchExpand.isOn(environment: environment, defaults: defaults),
			dismiss: FeatureFlag.peekPinchDismiss.isOn(environment: environment, defaults: defaults)
		)
	}
}

/// Hands the window's Peeks the page area motion while the page area moves between spaces
/// (DEV-1433), and lets no click reach them meanwhile. Each card follows its own page area
/// (`PeekPageAreaFollowing`).
private struct PeekFollowsPageArea: ViewModifier {
	let motion: BrowserPageAreaMotion

	func body(content: Content) -> some View {
		// The overlay is outside the content the motion is handed to, so it's handed here too.
		content
			.environment(\.browserPageAreaMotion, motion)
			.allowsHitTesting(!motion.isMoving)
	}
}

/// Which page area a window's Peek moves with during a space transition (DEV-1508, DEV-1517).
internal enum PeekPageAreaFollowing {
	/// The Peeks in front as the page area set out, `leaving` (the first's `stackID`, with those
	/// over it, DEV-1534), move with it. A parked Peek over
	/// the tab the space coming in shows moves in with that page area. Any other rests in its
	/// place: a Peek that comes back isn't moved by the page area that left.
	internal static func follower(
		for peek: PeekFeature.State,
		leaving: UUID?,
		arrival: BrowserPageAreaArrival?
	) -> BrowserPageAreaFollower {
		if peek.arrives(with: arrival) { return .incoming }
		if !peek.isHidden, peek.stackID == leaving { return .outgoing }
		return .none
	}
}

extension PeekFeature.State {
	/// Whether this Peek, parked, comes back with the page area a space transition brings in
	/// (DEV-1517): the space it was opened in, showing the tab it was opened over. A Peek on its
	/// way out, or over Little Arx, doesn't.
	internal func arrives(with arrival: BrowserPageAreaArrival?) -> Bool {
		guard
			let arrival,
			isHidden,
			phase == .idle,
			!isDismissed,
			source.host == .window,
			let tabID = source.tabID
		else { return false }

		return arrival.spaceID == source.spaceID.rawValue && arrival.tabID == tabID.rawValue
	}
}
