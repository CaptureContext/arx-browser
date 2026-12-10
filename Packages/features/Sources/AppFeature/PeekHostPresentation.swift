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

	internal func body(content: Content) -> some View {
		// A Peek parked with another space or tab isn't over this window now (DEV-1426).
		let peek = store.peeks.first { $0.source.windowID == windowID && !$0.isHidden }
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
			// A closing card's page behind comes back as the card goes (DEV-1509).
			.environment(\.browserRecedingPaneID, peek.flatMap { $0.phase == .releasing || $0.phase == .dismissing ? nil : $0.source.paneID })
			.environment(\.browserPeekBackgroundBlurRadius, backgroundBlurRadius(behind: peek))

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
						ForEach(store.scope(state: \.peeks, action: \.peeks)) { child in
							if child.source.windowID == windowID {
								// Each card over its own pane, parked or not: one framed by the Peek
								// in front, or by the window, moved and grew from there when it came
								// back (DEV-1508).
								let card = cardFrame(for: child.state, panes: panes, in: geometry)
								let anchor = anchor(for: child.state, card: card, in: geometry.size)

								// Positioned rather than offset: the reveal scales the whole positioned
								// view, so its anchor is measured in the overlay, where the click is.
								PeekCard(
									store: child,
									surface: surface,
									motion: pinch,
									card: card,
									expanded: expandedFrame(for: child.state, panes: panes, in: geometry),

									// The find bar's Previous and Next name the keys bound to them (DEV-1297).
									shortcuts: store.settings.keyboardShortcuts
								)

								// Closed, it goes where it is, with its page, before its tab is freed
								// (DEV-1509); then nothing is left to animate out.
								.browserPeekDismissal(isDismissed: child.isDismissed, anchor: anchor, reduceMotion: reduceMotion)
								.transition(.browserPeekReveal(
									anchor: child.isDismissed ? nil : anchor,
									reduceMotion: reduceMotion
								))
							}
						}
					}
					.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
					.modifier(PeekFollowsPageArea(
						motion: pageAreaMotion,
						isFollowing: peek != nil && peek?.id == pageAreaFollowerID,
						origin: geometry.frame(in: .global).origin
					))
				}
			}
			.onChange(of: pageAreaMotion.isMoving) { _, isMoving in
				// Only the Peek in front as the page area sets out moves with it.
				if isMoving { pageAreaFollowerID = store.peeks.first { $0.source.windowID == windowID && !$0.isHidden }?.id }
			}
			.onAppear {
				pinch.didStep = { [blurFader] scale in
					blurFader.fraction = BrowserPeekPinch.underlay(scale: scale).blurFraction
				}
			}
			.onChange(of: store.peeks.ids.elements) { _, ids in settlePinch(keeping: ids) }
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

	/// The page behind blurs further while the Peek's page loads, behind `ARX_PEEK_LOADING_BLUR`
	/// (DEV-1424), read as it's used, so Settings turns it on and off without a relaunch.
	private func backgroundBlurRadius(behind peek: PeekFeature.State?) -> CGFloat {
		guard let peek, peek.isLoadingPage, FeatureFlag.peekLoadingBlur.isOn()
		else { return BrowserMetrics.Peek.backgroundBlurRadius }

		return BrowserMetrics.Peek.loadingBackgroundBlurRadius
	}

	/// Over the pane the Peek came from, so the sidebar and other split panes stay visible.
	/// Little Arx has no viewer panes and keeps the window-inset card.
	private func cardFrame(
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

	/// Where the card's page fills what the Peek is over, as the tab it becomes does: the pane's
	/// page, below the header the pane will draw over the Peek's page as a tab (a split pane's,
	/// or the developer header over a local page), or the whole of a Little Arx window.
	private func expandedFrame(
		for peek: PeekFeature.State?,
		panes: [UUID: BrowserPeekPaneAnchors],
		in geometry: GeometryProxy
	) -> CGRect {
		let anchors = peek.flatMap { panes[$0.source.paneID] }
		let url: URL? = peek.map { $0.viewer.navigation.url ?? $0.tab.restoration.url }
		let pane = anchors.flatMap { anchors in anchors.pane.map { anchors.page(inPane: geometry[$0], showing: url) } }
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

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(
		store: StoreOf<PeekFeature>,
		surface: BrowserSurfaceClient,
		motion: BrowserPeekPinchMotion,
		card: CGRect,
		expanded: CGRect,
		shortcuts: [ShortcutBinding]
	) {
		self.store = store
		self.surface = surface
		self.motion = motion
		self.card = card
		self.expanded = expanded
		self.shortcuts = shortcuts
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
			.environment(\.browserPeekCardGeometry, geometry)
			.environment(\.browserSurfaceIsInteractive, true)
			.environment(\.browserShortcuts, shortcuts)

			// A close the page refused, or a promotion that failed, leaves the Peek open.
			.onChange(of: store.phase) { _, phase in
				if phase == .idle, motion.ownerID == store.id { motion.settle(to: 1) }
			}

			// Parked and back, the card goes and comes with its tab's page, at once, frame and
			// all: never sliding or growing from where it stood over another tab (DEV-1508).
			.transaction(value: store.isHidden) { $0.animation = nil }
	}

	/// The card's page: its frame without the buttons beside it.
	private static func page(of frame: CGRect) -> CGRect {
		let controls: CGFloat = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
		return CGRect(x: frame.minX, y: frame.minY, width: max(0, frame.width - controls), height: frame.height)
	}

	/// The card, or nothing while the Peek is parked with another space or tab (DEV-1426). It goes
	/// and comes at once, with the space's page: only opening and closing a Peek animate.
	@ViewBuilder
	private func card(in frame: CGRect) -> some View {
		ZStack {
			if !store.isHidden {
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

/// Moves the window's Peek with the page area of the tab that opened it while the page area moves
/// between spaces (DEV-1433), as it follows a pinch, and lets no click reach it meanwhile. It's
/// clipped where the pages are, so it goes under the sidebar with its page (DEV-1508).
private struct PeekFollowsPageArea: ViewModifier {
	let motion: BrowserPageAreaMotion
	let isFollowing: Bool
	let origin: CGPoint

	func body(content: Content) -> some View {
		// The overlay is outside the content the motion is handed to, so it's handed here too.
		content
			.followsPageAreaMotion(isFollowing: isFollowing, origin: origin)
			.environment(\.browserPageAreaMotion, motion)
			.allowsHitTesting(!motion.isMoving)
	}
}
