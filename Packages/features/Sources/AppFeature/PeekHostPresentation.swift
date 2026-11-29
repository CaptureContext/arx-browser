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
			.transformEnvironment(\.suppressedBrowserTabs) { tabs in
				if let peek, !peek.isTemporary { tabs.insert(peek.tab.id) }
			}
			.environment(\.browserSurfaceIsInteractive, peek == nil)
			.environment(\.browserRecedingPaneID, peek.flatMap { $0.phase == .releasing ? nil : $0.source.paneID })
			.environment(\.browserPeekBackgroundBlurRadius, backgroundBlurRadius(behind: peek))

			// The tab it came from shows the peeked site's favicon in the sidebar (DEV-1224).
			.environment(\.browserPeekedTab, peek?.peekedTab)
			.allowsHitTesting(peek == nil)
			.accessibilityHidden(peek != nil)
			.background { BrowserScreenPointProbe(converter: screenPoints) }
			.overlayPreferenceValue(BrowserPeekPaneBoundsKey.self) { panes in
				GeometryReader { geometry in
					let card = cardFrame(for: peek, panes: panes, in: geometry)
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
								// Positioned rather than offset: the reveal scales the whole positioned
								// view, so its anchor is measured in the overlay, where the click is.
								PeekCard(
									store: child,
									surface: surface,
									card: card,
									expanded: expandedFrame(for: peek, panes: panes, in: geometry),

									// The find bar's Previous and Next name the keys bound to them (DEV-1297).
									shortcuts: store.settings.keyboardShortcuts
								)
								.transition(.browserPeekReveal(
									anchor: anchor(for: child.state, card: card, in: geometry.size),
									reduceMotion: reduceMotion
								))
							}
						}
					}
					.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
				}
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
		panes: [UUID: Anchor<CGRect>],
		in geometry: GeometryProxy
	) -> CGRect {
		if let anchor = peek.flatMap({ panes[$0.source.paneID] }) {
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

	/// Where the card's page fills what the Peek is over, as the tab it becomes does: the pane, or
	/// the whole of a Little Arx window.
	private func expandedFrame(
		for peek: PeekFeature.State?,
		panes: [UUID: Anchor<CGRect>],
		in geometry: GeometryProxy
	) -> CGRect {
		let pane = peek.flatMap { panes[$0.source.paneID] }.map { geometry[$0] }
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
/// it, each behind its own feature flag. The card is resized, not scaled, so its page is laid
/// out at the size it's shown at, and reaches the tab's size as it becomes one.
private struct PeekCard: View {
	private let store: StoreOf<PeekFeature>
	private let surface: BrowserSurfaceClient
	private let card: CGRect
	private let expanded: CGRect
	private let shortcuts: [ShortcutBinding]

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	/// The fingers' scale while a pinch has the card, and where it settles: 1 at rest.
	@SwiftUI.State
	private var pinchScale: CGFloat

	fileprivate init(
		store: StoreOf<PeekFeature>,
		surface: BrowserSurfaceClient,
		card: CGRect,
		expanded: CGRect,
		shortcuts: [ShortcutBinding]
	) {
		self.store = store
		self.surface = surface
		self.card = card
		self.expanded = expanded
		self.shortcuts = shortcuts
		self._pinchScale = .init(initialValue: 1)
	}

	fileprivate var body: some View {
		// Reduce Motion: the pinch still opens or closes the Peek, and the card stays its size.
		let frame = reduceMotion ? card : BrowserPeekPinch.frame(card: card, expanded: expanded, scale: pinchScale)
		card(in: frame)
			.frame(width: frame.width, height: frame.height)
		.environment(\.browserSurfaceIsInteractive, true)
		.environment(\.browserShortcuts, shortcuts)

		// Fading isn't motion: it stays under Reduce Motion.
		.opacity(BrowserPeekPinch.opacity(scale: pinchScale))
		.background {
			BrowserPeekPinchTracker(
				isEnabled: store.phase == .idle && !store.isHidden,
				allows: { PeekPinchFlags.allowed() },
				changed: { pinchScale = $0 },
				ended: pinchEnded
			)
		}
		.position(x: frame.midX, y: frame.midY)

		// A close the page refused, or a promotion that failed, leaves the Peek open.
		.onChange(of: store.phase) { _, phase in
			if phase == .idle { settle(at: 1) }
		}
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

	private func pinchEnded(_ outcome: BrowserPeekPinch.Outcome) {
		switch outcome {
		case .expand:
			// On to the pane's size while the page is handed to its tab.
			settle(at: BrowserMetrics.Peek.Pinch.fullExpansionScale)
			store.send(.ui(.promote(.tab)))

		case .dismiss:
			// Left where the fingers let go; closing takes it from there.
			store.send(.ui(.close))

		case .springBack:
			settle(at: 1)
		}
	}

	private func settle(at scale: CGFloat) {
		guard pinchScale != scale else { return }
		withAnimation(reduceMotion ? BrowserPeekMotion.fade : BrowserPeekMotion.pinchSettle) { pinchScale = scale }
	}
}

/// Peek's two pinch feature flags (DEV-1425), read as a pinch begins, so Settings turns them on
/// and off without a relaunch.
internal enum PeekPinchFlags {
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
