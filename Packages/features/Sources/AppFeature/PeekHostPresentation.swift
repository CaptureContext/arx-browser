import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
import PeekFeature
import SwiftUI
import _ComposableArchitecture

/// A window's Peeks (DEV-1529): each is drawn inside the tab content of the pane that shows its
/// tab (`BrowserTabPeekSlot`), so a tab switch takes it away with its tab and brings it back with
/// it, and nothing parks it in the window. The window keeps what is the window's: the
/// click-outside area, with a hole where the card is, the page behind's blur and recede, the
/// pinch, and, until the space transition moves space content, the Peek that comes in with its
/// space over the stage (DEV-1517). Little Arx has no panes: its card stays over the window.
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

	/// What the panes' tab Peek slots read that changes, so the slot handed to them stays the same
	/// and no pane renders when it changes.
	@SwiftUI.State
	private var tabPeeks: PeekTabSlotModel = .init()

	/// The slot each pane draws its tab's Peeks through, the same one for the window's life.
	@SwiftUI.State
	private var slotID: UUID = .init()

	internal func body(content: Content) -> some View {
		// A Peek parked with another space or tab isn't over this window now (DEV-1426).
		let peek = store.peeks.first { $0.source.windowID == windowID && !$0.isHidden }
		let window = windowID == store.main.id ? store.main : store.windows[id: windowID]
		let isLittleArx: Bool = store.littleWindows[id: windowID] != nil
		let sourcePaneID = isLittleArx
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

			// Each pane draws its tab's Peeks in its tab content (DEV-1529).
			.environment(\.browserTabPeekSlot, isLittleArx ? nil : tabPeekSlot)

			// Little Arx's card is over the window, outside its content; a pane's card is inside it,
			// and the click-outside area over the content leaves the card out instead.
			.allowsHitTesting(!isLittleArx || peek == nil)
			.accessibilityHidden(isLittleArx && peek != nil)
			.background { BrowserScreenPointProbe(converter: screenPoints) }
			.overlayPreferenceValue(BrowserTabPeekCardFrameKey.self) { frontCard in
				GeometryReader { geometry in
					ZStack(alignment: .topLeading) {
						if peek != nil {
							// Clicking anywhere outside the card dismisses it.
							PeekClickOutside(hole: isLittleArx ? nil : frontCard.map { geometry[$0] }) {
								store.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID))))
							}
						}
						let origin: CGPoint = geometry.frame(in: .global).origin
						ForEach(store.scope(state: \.peeks, action: \.peeks)) { child in
							// A pane's Peek is in its tab content. Over the window: Little Arx's, and a
							// parked Peek over the tab the space coming in shows, which comes in with its
							// page over the stage before the hand-off (DEV-1517).
							let isArriving: Bool = child.state.arrives(with: pageAreaMotion.arrival)
							if child.source.windowID == windowID, isLittleArx || isArriving {
								let card = isArriving
								? arrivingFrame(for: child.state, origin: origin) ?? windowFrame(in: geometry.size)
								: windowFrame(in: geometry.size)
								let anchor = PeekCardAnchor.unit(
									for: child.state,
									transition: store.peekTransitions[child.id],
									card: card,
									in: geometry.size,
									screenPoints: screenPoints
								)
								PeekCard(
									store: child,
									surface: surface,
									motion: pinch,
									card: card,
									expanded: BrowserMetrics.Peek.expandedFrame(inPane: CGRect(origin: .zero, size: geometry.size)),

									// The find bar's Previous and Next name the keys bound to them (DEV-1297).
									shortcuts: store.settings.keyboardShortcuts,
									isArriving: isArriving
								)
								.environment(\.browserShowsDeveloperHeaders, showsDeveloperHeaders)
								.followsPageAreaMotion(isArriving ? .incoming : .none, origin: origin, under: tabPeeks.floatingSidebar)
								.browserPeekDismissal(isDismissed: child.isDismissed, anchor: anchor, reduceMotion: reduceMotion)
								.transition(.browserPeekReveal(
									anchor: child.isDismissed ? nil : anchor,
									reduceMotion: reduceMotion
								))
							}
						}
					}
					.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
					.modifier(PeekFollowsPageArea(motion: pageAreaMotion))
				}
			}
			.onPreferenceChange(BrowserFloatingSidebarFrameKey.self) { tabPeeks.floatingSidebar = $0 }
			.onChange(of: pageAreaMotion.isMoving) { _, isMoving in
				// Only the Peek in front as the page area sets out moves with it.
				if isMoving { tabPeeks.leavingID = store.peeks.first { $0.source.windowID == windowID && !$0.isHidden }?.id }
			}
			.onAppear {
				pinch.didStep = { [blurFader] scale in
					blurFader.fraction = BrowserPeekPinch.underlay(scale: scale).blurFraction
				}
			}
			.onChange(of: store.peeks.ids.elements) { _, ids in settlePinch(keeping: ids) }
	}

	/// The panes' slot: each draws the Peeks of the tab it shows (`PeekTabContent`).
	private var tabPeekSlot: BrowserTabPeekSlot {
		.init(id: slotID) { [store, windowID, surface, pinch, tabPeeks] placement in
			AnyView(PeekTabContent(
				store: store,
				windowID: windowID,
				placement: placement,
				surface: surface,
				pinch: pinch,
				model: tabPeeks
			))
		}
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
	/// with it (DEV-1517); over its own pane when that space shows a Split View (DEV-1529).
	private func arrivingFrame(
		for peek: PeekFeature.State,
		origin: CGPoint
	) -> CGRect? {
		let pane: CGRect? = peek.source.tabID.flatMap { pageAreaMotion.arrival?.paneFrame(showing: $0.rawValue) }
		guard let page = pane ?? pageAreaMotion.cardFrame else { return nil }
		return BrowserMetrics.Peek.frame(inPane: page.offsetBy(dx: -origin.x, dy: -origin.y))
	}

	/// Little Arx has no viewer panes and keeps the window-inset card.
	private func windowFrame(in size: CGSize) -> CGRect {
		let inset = BrowserMetrics.Peek.inset(in: size)
		return CGRect(
			x: inset.width,
			y: inset.height,
			width: max(0, size.width - 2 * inset.width),
			height: max(0, size.height - 2 * inset.height)
		)
	}

	/// Developer mode and its header preference, for the developer header over a local page in a
	/// Peek (DEV-1535).
	private var showsDeveloperHeaders: Bool {
		store.settings.general.developerModeEnabled && store.settings.general.developerHeaderEnabled
	}
}

/// What a window's tab Peek slots read that changes while the slot stays the same (DEV-1529).
@MainActor
@Observable
internal final class PeekTabSlotModel {
	/// The Peek in front as the page area set out between spaces, the one that moves with it. A
	/// Peek that comes back with the space coming in isn't moved by the page area that left
	/// (DEV-1508).
	internal var leavingID: UUID?

	/// The window's sidebar while it floats over the page, which a Peek moving with its page goes
	/// under (DEV-1508).
	internal var floatingSidebar: BrowserFloatingSidebarFrame?

	internal init() {
		self.leavingID = nil
		self.floatingSidebar = nil
	}
}

/// A pane's tab's Peeks, inside its tab content (DEV-1529): over the page behind, framed in the
/// pane, from the bottom of the stack up. Only what a Peek changes renders it: a scroll in the
/// page behind changes nothing here.
internal struct PeekTabContent: View {
	internal let store: StoreOf<AppFeature>
	internal let windowID: UUID
	internal let placement: BrowserTabPeekPlacement
	internal let surface: BrowserSurfaceClient
	internal let pinch: BrowserPeekPinchMotion
	internal let model: PeekTabSlotModel

	@SwiftUI.State
	private var screenPoints: BrowserScreenPointConverter = .init()

	internal var body: some View {
		let _ = RenderTrace.body("PeekTabContent")
		GeometryReader { geometry in
			let pane = CGRect(origin: .zero, size: geometry.size)
			let origin: CGPoint = geometry.frame(in: .global).origin
			let card: CGRect = BrowserMetrics.Peek.frame(inPane: pane)
			let hasPeek: Bool = store.peeks.contains { Self.shows($0, in: placement, windowID: windowID) }
			ZStack(alignment: .topLeading) {
				// In a layer of its own, which a space transition moves with the tab's page
				// (DEV-1529). One per tab: another tab's content takes this one's place at once,
				// so its Peeks don't animate out or in.
				BrowserLayerHosted(tabID: placement.tabID, card: card, isActive: hasPeek) {
					PeekStack(
						store: store,
						windowID: windowID,
						placement: placement,
						surface: surface,
						pinch: pinch,
						model: model,
						screenPoints: screenPoints,
						pane: pane,
						origin: origin
					)
				}
				.id(placement.tabID)

				// The front card's place, which the window's click-outside area leaves out.
				if hasPeek {
					Color.clear
						.frame(width: card.width, height: card.height)
						.offset(x: card.minX, y: card.minY)
						.anchorPreference(key: BrowserTabPeekCardFrameKey.self, value: .bounds) { $0 }
						.allowsHitTesting(false)
				}
			}
			.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
		}
		.background { BrowserScreenPointProbe(converter: screenPoints) }

		// The tab content's Peek is the page a pane keeps in place while it moves, as it was over
		// the window (DEV-1537 only frees a Split View's own pages).
		.environment(\.browserPageKeepsPlaceWhileMoving, true)
	}

	/// Whether this tab content draws `peek`: the window's Peek over the tab the pane shows, not
	/// one over Little Arx or on its way in with another space (DEV-1517). One parked with another
	/// space isn't drawn even where its tab is shown, as a Favorite is in every space of its profile
	/// (DEV-1426): it's that space's Peek.
	internal static func shows(
		_ peek: PeekFeature.State,
		in placement: BrowserTabPeekPlacement,
		windowID: UUID
	) -> Bool {
		peek.source.windowID == windowID
		&& peek.source.host == .window
		&& peek.source.tabID == placement.tabID
		&& !peek.isHidden
	}

	/// Whether `peek` is the one in front in this tab content, the one a click outside closes.
	internal static func isFront(
		_ peek: PeekFeature.State,
		in placement: BrowserTabPeekPlacement,
		windowID: UUID
	) -> Bool {
		shows(peek, in: placement, windowID: windowID)
	}
}

/// A tab's Peeks, bottom first, in the tab content's layer host (DEV-1529). It reads the Peeks
/// itself, so opening or closing one updates it in place, with the card's own motion.
private struct PeekStack: View {
	let store: StoreOf<AppFeature>
	let windowID: UUID
	let placement: BrowserTabPeekPlacement
	let surface: BrowserSurfaceClient
	let pinch: BrowserPeekPinchMotion
	let model: PeekTabSlotModel
	let screenPoints: BrowserScreenPointConverter

	/// The pane, and its top-left in the window content.
	let pane: CGRect
	let origin: CGPoint

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	var body: some View {
		let card: CGRect = BrowserMetrics.Peek.frame(inPane: pane)
		ZStack(alignment: .topLeading) {
			ForEach(store.scope(state: \.peeks, action: \.peeks)) { child in
				if PeekTabContent.shows(child.state, in: placement, windowID: windowID) {
					let anchor = PeekCardAnchor.unit(
						for: child.state,
						transition: store.peekTransitions[child.id],
						card: card,
						in: pane.size,
						screenPoints: screenPoints
					)
					PeekCard(
						store: child,
						surface: surface,
						motion: pinch,
						card: card,
						expanded: expandedFrame(for: child.state),

						// The find bar's Previous and Next name the keys bound to them (DEV-1297).
						shortcuts: store.settings.keyboardShortcuts
					)

					// A local page in the card has the developer header the pane would draw
					// (DEV-1535).
					.environment(\.browserShowsDeveloperHeaders, showsDeveloperHeaders)

					// The page area leaving between spaces moves its Peek with it, clipped where
					// the pages are and under a floating sidebar (DEV-1508).
					.followsPageAreaMotion(
						PeekPageAreaFollowing.follower(for: child.state, leaving: model.leavingID, arrival: nil),
						origin: origin,
						under: model.floatingSidebar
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
		.frame(width: pane.width, height: pane.height, alignment: .topLeading)
	}

	/// Developer mode and its header preference, for the developer header over a local page in a
	/// Peek (DEV-1535).
	private var showsDeveloperHeaders: Bool {
		store.settings.general.developerModeEnabled && store.settings.general.developerHeaderEnabled
	}

	/// Where the card's page fills the pane, as the tab it becomes does: the pane's page, below the
	/// header the pane will draw over the Peek's page as a tab (a split pane's). A local page brings
	/// its developer header in the card, so it fills the pane, header and all, and the header stays
	/// where it is (DEV-1535).
	private func expandedFrame(for peek: PeekFeature.State) -> CGRect {
		let url: URL? = peek.viewer.navigation.url ?? peek.tab.restoration.url
		let page = BrowserPeekPaneAnchors(headers: placement.headers)
			.page(inPane: pane, showing: url, headerInCard: showsDeveloperHeaders)
		return BrowserMetrics.Peek.expandedFrame(inPane: page)
	}
}

/// The clicked link in a card's space, kept on the card so a link in the pane's margin grows the
/// card from its nearest edge. A promotion keeps the page where it is.
internal enum PeekCardAnchor {
	@MainActor
	internal static func unit(
		for peek: PeekFeature.State,
		transition: PeekTransition?,
		card: CGRect,
		in size: CGSize,
		screenPoints: BrowserScreenPointConverter
	) -> UnitPoint? {
		if case .promote = transition { return nil }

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

/// Clicking anywhere outside the Peek's card closes it. A card inside its tab content lies under
/// this area, which leaves a hole where it is (DEV-1529).
private struct PeekClickOutside: View {
	let hole: CGRect?
	let dismiss: () -> Void

	var body: some View {
		Color.clear
			.contentShape(PeekClickOutsideShape(hole: hole), eoFill: true)
			.onTapGesture(perform: dismiss)
			.accessibilityHidden(true)
	}
}

/// The window less the card's hole, filled even-odd.
internal struct PeekClickOutsideShape: Shape {
	let hole: CGRect?

	func path(in rect: CGRect) -> Path {
		var path = Path(rect)
		if let hole {
			let inside = hole.intersection(rect)
			if !inside.isNull, !inside.isEmpty { path.addRect(inside) }
		}
		return path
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

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	internal init(
		store: StoreOf<PeekFeature>,
		surface: BrowserSurfaceClient,
		motion: BrowserPeekPinchMotion,
		card: CGRect,
		expanded: CGRect,
		shortcuts: [ShortcutBinding],
		isArriving: Bool = false
	) {
		self.store = store
		self.surface = surface
		self.motion = motion
		self.card = card
		self.expanded = expanded
		self.shortcuts = shortcuts
		self.isArriving = isArriving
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
			.transaction(value: isArriving) { $0.animation = nil }

			// Coming in, it isn't in front yet: nothing reaches it until the window shows its tab.
			.allowsHitTesting(!isArriving)
	}

	/// The card's page: its frame without the buttons beside it.
	private static func page(of frame: CGRect) -> CGRect {
		let controls: CGFloat = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
		return CGRect(x: frame.minX, y: frame.minY, width: max(0, frame.width - controls), height: frame.height)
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
	/// The Peek in front as the page area set out, `leaving`, moves with it. A parked Peek over
	/// the tab the space coming in shows moves in with that page area. Any other rests in its
	/// place: a Peek that comes back isn't moved by the page area that left.
	internal static func follower(
		for peek: PeekFeature.State,
		leaving: UUID?,
		arrival: BrowserPageAreaArrival?
	) -> BrowserPageAreaFollower {
		if peek.arrives(with: arrival) { return .incoming }
		if !peek.isHidden, peek.id == leaving { return .outgoing }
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

		return arrival.spaceID == source.spaceID.rawValue && arrival.shows(tabID.rawValue)
	}
}
