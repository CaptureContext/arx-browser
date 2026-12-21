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

	/// What the window's content had before this host set it for the page behind a Peek, which a
	/// Peek in a pane's tab content takes back (`PeekCardEnvironment`).
	@Environment(\.suppressedBrowserTabs)
	private var outerSuppressedTabs

	@Environment(\.browserSurfaceIsInteractive)
	private var outerIsInteractive

	@Environment(\.browserPeekRecedeEndsAtOnce)
	private var outerRecedeEndsAtOnce

	@Environment(\.browserSurfaceBlurFader)
	private var outerBlurFader

	@Environment(\.browserRecedingPage)
	private var outerRecedingPage

	@Environment(\.browserPeekedTab)
	private var outerPeekedTab

	@Environment(\.browserPeekActions)
	private var outerPeekActions

	@SwiftUI.State
	private var screenPoints: BrowserScreenPointConverter = .init()

	/// The pinch over this window's Peek, which its card and the page behind follow on every
	/// frame without rendering this body (29 Nov 2026).
	@SwiftUI.State
	private var pinch: BrowserPeekPinchMotion = .init()

	/// The page behind's own blur, which the pinch clears as it closes the Peek.
	@SwiftUI.State
	private var blurFader: BrowserSurfaceBlurFader = .init()

	/// The pinched Peek's own page's blur, which the pinch brings on as it closes the Peek.
	@SwiftUI.State
	private var closeBlurFader: BrowserSurfaceBlurFader = .init(fraction: 0)

	/// Whether the window's page area is moving between spaces, which draws the Peek with its tab
	/// meanwhile (DEV-1433).
	@SwiftUI.State
	private var pageAreaMotion: BrowserPageAreaMotion = .init()


	/// The slot each pane draws its tab's Peeks through, the same one for the window's life.
	@SwiftUI.State
	private var slotID: UUID = .init()

	internal func body(content: Content) -> some View {
		// A Peek parked with another space or tab isn't over this window now (DEV-1426). Each pane
		// of a Split View may have a stack of its own (DEV-1536 (b)): `peek` is the active pane's,
		// `shown` every one up over the window.
		let shown = store.peeks.filter { $0.source.windowID == windowID && !$0.isHidden }
		let window = windowID == store.main.id ? store.main : store.windows[id: windowID]
		let activeTab = window.flatMap { $0.viewer.panes[id: $0.viewer.activePaneID]?.item.tab?.id }
		let peek = shown.filter { $0.source.tabID == activeTab }.max { $0.depth < $1.depth } ?? shown.first
		let isLittleArx: Bool = store.littleWindows[id: windowID] != nil
		let sourcePaneID = isLittleArx
		? windowID : window.flatMap { $0.isPrivate ? nil : $0.viewer.activePaneID }
		content
			// Set first, so it's what this host found, not what it sets below.
			.environment(\.peekCardEnvironment, .init(
				suppressedTabs: outerSuppressedTabs,
				isInteractive: outerIsInteractive,
				recedeEndsAtOnce: outerRecedeEndsAtOnce,
				blurFader: outerBlurFader,
				recedingPage: outerRecedingPage,
				peekedTab: outerPeekedTab,
				peekActions: outerPeekActions
			))
			.environment(\.browserPeekActions, sourcePaneID == nil ? nil : .init { tabID in
				guard let sourcePaneID else { return }
				store.send(.peekPresentation(.ui(.peekTab(.init(rawValue: tabID), sourceWindowID: windowID, sourcePaneID: sourcePaneID))))
			})

			// Added to what the host suppresses already, such as a page in full screen (DEV-949).
			// A Peek handing its page to its tab lets the pane take it.
			.transformEnvironment(\.suppressedBrowserTabs) { tabs in
				for peek in shown where !peek.isTemporary && !peek.isYielding { tabs.insert(peek.tab.id) }

				// Under a stack two levels deep or more, the pane's own page is below the page
				// behind (DEV-1534): it leaves the window until the levels over it close, so a pane
				// keeps at most two live pages. It's back as the second level starts to close.
				for tabID in Set(shown.compactMap(\.source.tabID)) {
					let stack = shown.filter { $0.source.tabID == tabID }
					if stack.contains(where: { $0.depth > 1 && !$0.isDismissed && $0.phase != .releasing }) {
						tabs.insert(tabID)
					}
				}
			}
			// Little Arx is all Peek while one is open. A window keeps its panes: only the page
			// behind the Peek stops taking input (`ViewerView`), and a click in another pane of a
			// Split View reaches it and leaves the Peek open (DEV-1536 (a), Max, 12 Dec 2026).
			.environment(\.browserSurfaceIsInteractive, isLittleArx ? shown.isEmpty : outerIsInteractive)
			// A closing card's page behind comes back as the card goes (DEV-1509). The page behind
			// is the Peek's tab, wherever it's shown (DEV-1528): parking the Peek in the same update
			// that shows another tab, the other tab comes in sharp.
			// Every pane's, under the first level of its own stack (DEV-1536 (b)).
			.environment(\.browserRecedingPage, BrowserRecedingPage(shown.compactMap { peek in
				peek.parentID != nil || peek.phase == .releasing || peek.phase == .dismissing
				? nil
				: .init(paneID: peek.source.paneID, tabID: peek.source.tabID, peekID: peek.id)
			}))

			// Under a card grown to the tab's page, the page behind comes back at once, covered.
			.environment(\.browserPeekRecedeEndsAtOnce, shown.contains { $0.handsOver })
			.environment(\.browserPeekPinchMotion, pinch)
			.environment(\.browserSurfaceBlurFader, blurFader)
			.environment(\.browserPeekCloseBlurFader, closeBlurFader)
			.environment(\.browserPageAreaMotion, pageAreaMotion)

			// The tab it came from shows the peeked site's favicon in the sidebar (DEV-1224).
			.environment(\.browserPeekedTab, peek?.peekedTab)

			// Each pane draws its tab's Peeks in its tab content (DEV-1529).
			.environment(\.browserTabPeekSlot, isLittleArx ? nil : tabPeekSlot)

			// Little Arx's card is over the window, outside its content; a pane's card is inside it,
			// with its click-outside area over its own pane.
			.allowsHitTesting(!isLittleArx || shown.isEmpty)
			.accessibilityHidden(isLittleArx && !shown.isEmpty)
			.background { BrowserScreenPointProbe(converter: screenPoints) }
			.overlay {
				GeometryReader { geometry in
					ZStack(alignment: .topLeading) {
						if isLittleArx {
							// Clicking anywhere outside the card dismisses it. A window's Peek
							// has this in its tab content, over its own pane only.
							if peek != nil {
								PeekClickOutside(hole: nil) {
									store.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID))))
								}
							}
							ForEach(store.scope(state: \.peeks, action: \.peeks)) { child in
								// Little Arx has no panes: its card is over the window.
								if child.source.windowID == windowID {
									let card = windowFrame(in: geometry.size)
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
										shortcuts: store.settings.keyboardShortcuts
									)
									.environment(\.browserShowsDeveloperHeaders, showsDeveloperHeaders)
									.browserPeekDismissal(isDismissed: child.isDismissed, anchor: anchor, reduceMotion: reduceMotion)
									.transition(.browserPeekReveal(
										anchor: child.isDismissed ? nil : anchor,
										reduceMotion: reduceMotion
									))
								}
							}
						}
					}
					.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)

					// No click reaches a Peek while the page area moves between spaces (DEV-1433).
					.allowsHitTesting(!pageAreaMotion.isMoving)
				}
			}
			.onAppear {
				pageAreaMotion.recedingTabs = { [store, windowID] arrival in
					Set(store.peeks.compactMap { peek in
						peek.source.windowID == windowID && peek.arrives(with: arrival) ? peek.source.tabID?.rawValue : nil
					})
				}
				pinch.didStep = { [weak pinch, blurFader, closeBlurFader] scale in
					// Only the page behind the pinched Peek clears (DEV-1536).
					blurFader.owner = pinch?.ownerID
					blurFader.fraction = BrowserPeekPinch.underlay(scale: scale).blurFraction
					closeBlurFader.fraction = BrowserPeekPinch.restoration(scale: scale)
				}
			}
			.onChange(of: store.peeks.ids.elements) { _, ids in settlePinch(keeping: ids) }
	}

	/// The panes' slot: each draws the Peeks of the tab it shows (`PeekTabContent`).
	private var tabPeekSlot: BrowserTabPeekSlot {
		.init(id: slotID) { [store, windowID, surface, pinch] placement in
			AnyView(PeekTabContent(
				store: store,
				windowID: windowID,
				placement: placement,
				surface: surface,
				pinch: pinch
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

/// A pane's tab's Peeks, inside its tab content (DEV-1529): over the page behind, framed in the
/// pane, from the bottom of the stack up. Only what a Peek changes renders it: a scroll in the
/// page behind changes nothing here.
internal struct PeekTabContent: View {
	internal let store: StoreOf<AppFeature>
	internal let windowID: UUID
	internal let placement: BrowserTabPeekPlacement
	internal let surface: BrowserSurfaceClient
	internal let pinch: BrowserPeekPinchMotion

	/// The window's page area motion, whose arrival names the space and tabs coming in.
	@Environment(\.browserPageAreaMotion)
	private var pageAreaMotion

	/// What the window had before its Peek host set it for the page behind.
	@Environment(\.peekCardEnvironment)
	private var cardEnvironment

	@SwiftUI.State
	private var screenPoints: BrowserScreenPointConverter = .init()

	internal var body: some View {
		let _ = RenderTrace.body("PeekTabContent")
		GeometryReader { geometry in
			let pane = CGRect(origin: .zero, size: geometry.size)
			let card: CGRect = BrowserMetrics.Peek.frame(inPane: pane)
			let arrival: BrowserPageAreaArrival? = placement.isArriving ? pageAreaMotion?.arrival : nil
			let hasPeek: Bool = store.peeks.contains { Self.shows($0, in: placement, windowID: windowID, arrival: arrival) }
			ZStack(alignment: .topLeading) {
				// A click in the pane outside the card closes the Peek; one in another pane of a
				// Split View reaches that pane and leaves it open (DEV-1536 (a), 12 Dec 2026).
				if hasPeek, !placement.isArriving {
					PeekClickOutside(hole: card) {
						store.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID))))
					}
					.allowsHitTesting(pageAreaMotion?.isMoving != true)
				}

				// In a layer of its own, which a space transition moves with the tab's page
				// (DEV-1529). One per tab: another tab's content takes this one's place at once,
				// so its Peeks don't animate out or in.
				// The card's page darkens with its page area; its buttons beside it don't.
				BrowserLayerHosted(
					tabID: placement.tabID,
					card: card,
					shade: PeekCardShade.page(of: card),
					shadeCornerRadius: BrowserMetrics.Peek.cornerRadius,
					isActive: hasPeek,
					isArriving: placement.isArriving
				) {
					PeekStack(
						store: store,
						windowID: windowID,
						placement: placement,
						surface: surface,
						pinch: pinch,
						screenPoints: screenPoints,
						pane: pane,
						arrival: arrival
					)
				}
				.id(placement.tabID)
				.modifier(PeekCardEnvironment.Restoring(environment: cardEnvironment))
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
	///
	/// Coming in with its space (`placement.isArriving`), the content draws instead the Peek parked
	/// over its tab that comes back with that space (`arrives(with:)`, DEV-1517): never the same Peek
	/// as the tab's content in its pane, which draws it only once it's in front.
	internal static func shows(
		_ peek: PeekFeature.State,
		in placement: BrowserTabPeekPlacement,
		windowID: UUID,
		arrival: BrowserPageAreaArrival? = nil
	) -> Bool {
		guard
			peek.source.windowID == windowID,
			peek.source.host == .window,
			peek.source.tabID == placement.tabID
		else { return false }
		if placement.isArriving { return peek.arrives(with: arrival) }
		return !peek.isHidden
	}

	/// The lowest level of a tab's stack that's drawn (DEV-1534): the one right under the top,
	/// which is its page behind. A level closing doesn't count as the top, so the one under it is
	/// drawn again as soon as it starts to go. 1 with one level or none.
	internal static func lowestLiveDepth(of stack: some Collection<PeekFeature.State>) -> Int {
		let open = stack.filter { !$0.isDismissed && $0.phase != .releasing }
		let top: Int = open.map(\.depth).max() ?? stack.map(\.depth).max() ?? 1
		return max(1, top - 1)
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

/// What a window's content had before its Peek host set it for the page behind a Peek, which a
/// Peek in a pane's tab content takes back (DEV-1529, 12 Dec 2026). Over the window, as it was,
/// the card was outside what the host sets; inside the pane, it's under it, and took the page
/// behind's settings for its own page: the pinch's blur fader, which blurs without easing, so the
/// first load's blur went at once instead of easing into focus (DEV-1533), and its page wasn't
/// interactive and, a Peek of a tab, was suppressed.
internal struct PeekCardEnvironment {
	var suppressedTabs: Set<BrowserCore.Tab.ID> = []
	var isInteractive: Bool = true
	var recedeEndsAtOnce: Bool = false
	var blurFader: BrowserSurfaceBlurFader? = nil
	var recedingPage: BrowserRecedingPage? = nil
	var peekedTab: BrowserPeekedTab? = nil
	var peekActions: BrowserPeekActions? = nil

	internal struct Restoring: ViewModifier {
		let environment: PeekCardEnvironment

		func body(content: Content) -> some View {
			content
				.environment(\.suppressedBrowserTabs, environment.suppressedTabs)
				.environment(\.browserSurfaceIsInteractive, environment.isInteractive)
				.environment(\.browserPeekRecedeEndsAtOnce, environment.recedeEndsAtOnce)
				.environment(\.browserSurfaceBlurFader, environment.blurFader)
				.environment(\.browserRecedingPage, environment.recedingPage)
				.environment(\.browserPeekedTab, environment.peekedTab)
				.environment(\.browserPeekActions, environment.peekActions)
		}
	}
}

extension EnvironmentValues {
	/// Set by a window's Peek host for the Peeks in its panes' tab content (DEV-1529).
	@Entry
	internal var peekCardEnvironment: PeekCardEnvironment = .init()
}

/// A tab's Peeks, bottom first, in the tab content's layer host (DEV-1529). It reads the Peeks
/// itself, so opening or closing one updates it in place, with the card's own motion.
private struct PeekStack: View {
	let store: StoreOf<AppFeature>
	let windowID: UUID
	let placement: BrowserTabPeekPlacement
	let surface: BrowserSurfaceClient
	let pinch: BrowserPeekPinchMotion
	let screenPoints: BrowserScreenPointConverter

	/// The pane, in its own space.
	let pane: CGRect

	/// The space coming in, for a tab's content coming in with it.
	let arrival: BrowserPageAreaArrival?

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	var body: some View {
		let card: CGRect = BrowserMetrics.Peek.frame(inPane: pane)
		let lowestLive: Int = PeekTabContent.lowestLiveDepth(
			of: store.peeks.filter { PeekTabContent.shows($0, in: placement, windowID: windowID, arrival: arrival) }
		)
		ZStack(alignment: .topLeading) {
			ForEach(store.scope(state: \.peeks, action: \.peeks)) { child in
				// Only the top level and the one right under it are drawn (DEV-1534, Max, 12 Dec
				// 2026): a level further down has no page in the window until the levels over it
				// close, so a pane keeps at most two live pages.
				if
					PeekTabContent.shows(child.state, in: placement, windowID: windowID, arrival: arrival),
					child.depth >= lowestLive || child.isDismissed
				{
					let expanded: CGRect = expandedFrame(for: child.state)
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

						// Covered by a Peek over it, it's that Peek's page behind (DEV-1534): it
						// fills the tab's page, laid out once at that size, and moves there by
						// transform (`PeekLevelMorph`), as the pinch's expanded page window.
						card: child.isCovered ? expanded : card,
						expanded: expanded,

						// The find bar's Previous and Next name the keys bound to them (DEV-1297).
						shortcuts: store.settings.keyboardShortcuts,

						// Parked and coming in with its space: drawn, but not in front yet.
						isArriving: placement.isArriving
					)
					.modifier(PeekLevelMorph(isCovered: child.isCovered, card: card, expanded: expanded, reduceMotion: reduceMotion))

					// Recedes as the page behind a Peek does: scaled back, blurred and dimmed. Its
					// engine page blurs its own layer (`PeekView`).
					.browserPeekCovered(child.isCovered, reduceMotion: reduceMotion)
					.allowsHitTesting(!child.isCovered)

					// A local page in the card has the developer header the pane would draw
					// (DEV-1535).
					.environment(\.browserShowsDeveloperHeaders, showsDeveloperHeaders)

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

/// The part of a Peek's card that a space transition darkens with its page area (DEV-1529): its
/// page, without the buttons beside it.
internal enum PeekCardShade {
	internal static func page(of card: CGRect) -> CGRect {
		let controls: CGFloat = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
		return CGRect(x: card.minX, y: card.minY, width: max(0, card.width - controls), height: card.height)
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
internal struct PeekClickOutside: View {
	let hole: CGRect?
	let dismiss: () -> Void

	var body: some View {
		Color.clear
			.contentShape(PeekClickOutsideShape(hole: hole), eoFill: true)
			.onTapGesture(perform: dismiss)
			.accessibilityHidden(true)
	}
}

/// The pane, or Little Arx's window, less the card's hole, filled even-odd.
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

/// A Peek level growing to the tab's page as another Peek opens over it, and back as that one
/// closes (DEV-1534). Its card is laid out once at its new frame and drawn where it was, then
/// moves there by transform only: its page isn't laid out again on every frame.
private struct PeekLevelMorph: ViewModifier {
	let isCovered: Bool
	let card: CGRect
	let expanded: CGRect
	let reduceMotion: Bool

	@SwiftUI.State
	private var from: CGRect?

	@SwiftUI.State
	private var progress: CGFloat = 1

	func body(content: Content) -> some View {
		let to: CGRect = isCovered ? expanded : card
		content
			.modifier(PeekLevelMorphEffect(from: from ?? to, to: to, progress: progress))
			.onChange(of: isCovered) { _, isCovered in
				guard !reduceMotion else { return }
				from = isCovered ? card : expanded
				progress = 0
				Task { @MainActor in
					withAnimation(BrowserPeekMotion.open) { progress = 1 }
				}
			}
	}
}

/// Draws a view laid out at `to` where `from` and `to` meet at `progress`.
private struct PeekLevelMorphEffect: GeometryEffect {
	let from: CGRect
	let to: CGRect
	var progress: CGFloat

	var animatableData: CGFloat {
		get { progress }
		set { progress = newValue }
	}

	func effectValue(size: CGSize) -> ProjectionTransform {
		guard progress < 1, to.width > 0, to.height > 0 else { return .init() }
		let shown = CGRect(
			x: from.minX + (to.minX - from.minX) * progress,
			y: from.minY + (to.minY - from.minY) * progress,
			width: from.width + (to.width - from.width) * progress,
			height: from.height + (to.height - from.height) * progress
		)
		let sx: CGFloat = shown.width / to.width
		let sy: CGFloat = shown.height / to.height
		return .init(CGAffineTransform(
			a: sx, b: 0, c: 0, d: sy,
			tx: shown.minX - sx * to.minX,
			ty: shown.minY - sy * to.minY
		))
	}
}

