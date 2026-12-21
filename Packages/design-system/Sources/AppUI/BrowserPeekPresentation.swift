import AppKit
import BrowserCore
import SwiftUI

// MARK: - Receding page

/// The page behind a window's Peek (DEV-1224): the tab the Peek was opened over, which shrinks
/// back a little, dims and blurs while the Peek shows. Keyed by the tab, not by the pane that
/// shows it (DEV-1528): a pane that switches to another tab shows that tab sharp at once, and the
/// Peek's tab is behind its Peek again as soon as a pane shows it, with nothing to animate. A Peek
/// opened over an empty pane has no tab, and is keyed by its pane.
///
/// Each pane of a Split View may have a Peek of its own (DEV-1536 (b)), so there's a page behind
/// for each: `others` holds the rest.
public struct BrowserRecedingPage: Equatable, Sendable {
	public var paneID: UUID
	public var tabID: BrowserCore.Tab.ID?
	public var peekID: UUID?
	public var others: [Entry]

	public struct Entry: Equatable, Sendable {
		public var paneID: UUID
		public var tabID: BrowserCore.Tab.ID?

		/// The Peek over the page, whose pinch alone the page follows (DEV-1536).
		public var peekID: UUID?

		public init(
			paneID: UUID,
			tabID: BrowserCore.Tab.ID?,
			peekID: UUID? = nil
		) {
			self.paneID = paneID
			self.tabID = tabID
			self.peekID = peekID
		}

		fileprivate func isShown(
			inPane paneID: UUID,
			tabID: BrowserCore.Tab.ID?
		) -> Bool {
			guard let ownTabID = self.tabID else { return tabID == nil && paneID == self.paneID }
			return tabID == ownTabID
		}
	}

	public init(
		paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) {
		self.paneID = paneID
		self.tabID = tabID
		self.peekID = nil
		self.others = []
	}

	/// The pages behind every Peek over a window, nil when there's none.
	public init?(_ entries: [Entry]) {
		guard let first = entries.first else { return nil }
		self.paneID = first.paneID
		self.tabID = first.tabID
		self.peekID = first.peekID
		self.others = Array(entries.dropFirst())
	}

	/// Whether the page of a pane that shows `tabID`, or nothing, is behind a Peek.
	public func isShown(
		inPane paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) -> Bool {
		entry(inPane: paneID, tabID: tabID) != nil
	}

	/// The Peek over the page of a pane that shows `tabID`, or nothing.
	public func peekID(
		inPane paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) -> UUID? {
		entry(inPane: paneID, tabID: tabID)?.peekID
	}

	private func entry(
		inPane paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) -> Entry? {
		([Entry(paneID: self.paneID, tabID: self.tabID, peekID: peekID)] + others)
			.first { $0.isShown(inPane: paneID, tabID: tabID) }
	}
}

extension EnvironmentValues {
	/// The page behind the window's Peek (`BrowserRecedingPage`).
	@Entry
	public var browserRecedingPage: BrowserRecedingPage? = nil
}

extension View {
	/// Scales this pane's page back and dims it while it's the page behind a Peek, and restores
	/// it on close. `tabID` is the tab the pane shows (DEV-1528).
	public func browserRecedesBehindPeek(
		paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) -> some View {
		modifier(BrowserPeekRecede(paneID: paneID, tabID: tabID))
	}

	/// Reports this pane's unscaled frame, so a Peek opened from it covers only this pane.
	///
	/// Apply it after `browserRecedesBehindPeek(paneID:)`: the frame sits beside the
	/// scaled page rather than inside it, so the card does not shrink with the page.
	public func browserPeekPaneBounds(_ paneID: UUID) -> some View {
		background {
			Color.clear.anchorPreference(
				key: BrowserPeekPaneBoundsKey.self,
				value: .bounds
			) { [paneID: .init(pane: $0)] }
		}
	}

	/// Reports which headers this pane draws over its page, so a Peek opened as a tab with a
	/// pinch grows to exactly the page that tab will have, under the header the tab will show,
	/// which may not be the one shown now (29 Nov 2026).
	public func browserPeekPaneHeaders(
		_ paneID: UUID,
		_ headers: BrowserPeekPaneHeaders
	) -> some View {
		background {
			Color.clear.preference(key: BrowserPeekPaneBoundsKey.self, value: [paneID: .init(headers: headers)])
		}
	}
}

/// The header a viewer pane draws over its page: the developer header over a local page, with
/// developer headers on (DEV-786), else a split pane's navigation row, else none.
public struct BrowserPeekPaneHeaders: Equatable, Sendable {
	public var showsDeveloperHeaders: Bool
	public var isSplit: Bool

	public init(
		showsDeveloperHeaders: Bool,
		isSplit: Bool
	) {
		self.showsDeveloperHeaders = showsDeveloperHeaders
		self.isSplit = isSplit
	}

	/// Whether the pane draws the developer header over a page at `url`.
	public func showsDeveloperHeader(over url: URL?) -> Bool {
		showsDeveloperHeaders && LocalDevelopment.isLocal(url)
	}

	/// How tall the header over a page at `url` is.
	public func height(over url: URL?) -> CGFloat {
		if showsDeveloperHeader(over: url) { return BrowserMetrics.PaneHeader.developerHeight }
		return isSplit ? BrowserMetrics.PaneHeader.height : 0
	}
}

/// A viewer pane's frame in the window, and the headers it draws over its page.
public struct BrowserPeekPaneAnchors: Sendable {
	public var pane: Anchor<CGRect>?
	public var headers: BrowserPeekPaneHeaders?

	public init(
		pane: Anchor<CGRect>? = nil,
		headers: BrowserPeekPaneHeaders? = nil
	) {
		self.pane = pane
		self.headers = headers
	}

	/// Where the pane would show a page at `url`, from the pane's frame: below the header it
	/// would draw over that page. With `headerInCard`, a Peek draws the developer header over a
	/// local page itself (DEV-1535), so that page fills the pane, header and all, and the card's
	/// header lands on the pane's.
	public func page(
		inPane pane: CGRect,
		showing url: URL?,
		headerInCard: Bool = false
	) -> CGRect {
		if headerInCard, LocalDevelopment.isLocal(url), headers?.showsDeveloperHeader(over: url) != false { return pane }
		let inset: CGFloat = min(headers?.height(over: url) ?? 0, pane.height)
		return CGRect(x: pane.minX, y: pane.minY + inset, width: pane.width, height: pane.height - inset)
	}
}

/// Every viewer pane's frame in the window, by pane ID.
public struct BrowserPeekPaneBoundsKey: PreferenceKey {
	public static let defaultValue: [UUID: BrowserPeekPaneAnchors] = [:]

	public static func reduce(
		value: inout [UUID: BrowserPeekPaneAnchors],
		nextValue: () -> [UUID: BrowserPeekPaneAnchors]
	) {
		value.merge(nextValue()) { old, new in
			.init(pane: new.pane ?? old.pane, headers: new.headers ?? old.headers)
		}
	}
}

private struct BrowserPeekRecede: ViewModifier {
	private let paneID: UUID
	private let tabID: BrowserCore.Tab.ID?

	@Environment(\.browserRecedingPage)
	private var recedingPage

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	fileprivate init(
		paneID: UUID,
		tabID: BrowserCore.Tab.ID?
	) {
		self.paneID = paneID
		self.tabID = tabID
	}

	fileprivate func body(content: Content) -> some View {
		let recedes = recedingPage?.isShown(inPane: paneID, tabID: tabID) == true
		content
			.modifier(BrowserPeekRecedeAmount(
				recedes: recedes,
				peekID: recedingPage?.peekID(inPane: paneID, tabID: tabID),
				reduceMotion: reduceMotion
			))

			// Only a Peek opening or closing animates its page. The pane showing another tab
			// shows it as it is, behind its own Peek or sharp, at once (DEV-1528): the tab before
			// it took its blur with it, and coming back to a Peek's tab finds it behind its Peek.
			.transaction(value: tabID) { $0.animation = nil }
			.animation(recedeAnimation, value: recedes)
	}

	/// A Peek that hands its page to the tab it became, under its card, lets the page go at once.
	private var recedeAnimation: Animation? {
		if endsAtOnce { return nil }
		return reduceMotion ? BrowserPeekMotion.fade : BrowserPeekMotion.open
	}

	@Environment(\.browserPeekRecedeEndsAtOnce)
	private var endsAtOnce
}

/// How far back the page behind a Peek is: all the way while the Peek is open, and back to itself
/// as a pinch closes the Peek, on every frame of it (29 Nov 2026). Reads the pinch's motion here,
/// so a frame of the pinch renders this modifier alone, and nothing of the page.
private struct BrowserPeekRecedeAmount: ViewModifier {
	private let recedes: Bool
	private let peekID: UUID?
	private let reduceMotion: Bool

	@Environment(\.browserPeekPinchMotion)
	private var motion

	fileprivate init(
		recedes: Bool,
		peekID: UUID?,
		reduceMotion: Bool
	) {
		self.recedes = recedes
		self.peekID = peekID
		self.reduceMotion = reduceMotion
	}

	fileprivate func body(content: Content) -> some View {
		let _ = RenderTrace.body("BrowserPeekRecedeAmount")

		// Read only behind the pinched Peek, so a pinch over another pane's Peek renders nothing
		// here, and leaves this page behind its own (DEV-1536).
		let follows: Bool = recedes && motion?.follows(peekID) == true
		let underlay: BrowserPeekPinch.Underlay = recedes
		? BrowserPeekPinch.underlay(scale: follows ? motion?.scale ?? 1 : 1, reduceMotion: reduceMotion)
		: .init(recede: 0, scale: 1, blurFraction: 0, opacity: 1)
		content
			// Blurred rather than covered (25 Nov 2026): the page stays itself, out of focus. An
			// engine's page blurs its own layer (`browserSurfaceBlurRadius`).
			.blur(radius: BrowserMetrics.Peek.backgroundBlurRadius * underlay.blurFraction)

			// The card's hairline stays sharp over its blurred page, so the page behind still
			// reads as a card (12 Dec 2026: the blur took it away). It stays with the card's place
			// while the page area moves, as the card's own hairline does (12 Dec 2026, Max: the
			// stroke was "baked into the window" after leaving a split).
			.overlay {
				if underlay.recede > 0 {
					RecedingPageHairline(opacity: Double(underlay.recede))
						.hiddenWhilePageAreaMoves()
				}
			}

			// Scaled back far enough for the blur's spread to stay inside the pane (DEV-1528),
			// measured as it's drawn, so a resize renders nothing here.
			.visualEffect { [underlay] effect, geometry in
				effect.scaleEffect(underlay.scale(in: geometry.size))
			}

			// Dimming isn't motion: it stays under Reduce Motion, as a crossfade.
			.opacity(underlay.opacity)
	}
}

/// The page card's hairline over a page receding behind a Peek, drawn after its blur.
private struct RecedingPageHairline: View {
	let opacity: Double

	@Environment(\.browserPageIsFullBleed)
	private var isFullBleed

	var body: some View {
		RoundedRectangle(cornerRadius: BrowserMetrics.PageCard.cornerRadius, style: .continuous)
			.strokeBorder(BrowserTheme.pageBorder, lineWidth: BrowserMetrics.PageCard.borderWidth)
			.opacity(isFullBleed ? 0 : opacity)
			.allowsHitTesting(false)
	}
}

// MARK: - Reveal

public enum BrowserPeekMotion {
	public static let open: Animation = .spring(duration: 0.34, bounce: 0.1)

	/// How long a Peek's card takes to close, and its spring.
	public static let closeDuration: TimeInterval = 0.26
	public static let close: Animation = .spring(duration: closeDuration, bounce: 0)
	public static let fade: Animation = .easeOut(duration: 0.15)

	/// How long a closing Peek's card stays up, with its page, before its tab is freed (DEV-1509):
	/// its close, settled. The card's spring has reached 1% of its way by `closeDuration`, and is
	/// out of sight; this leaves a couple of frames more.
	public static let dismissalHold: Duration = .milliseconds(300)

	/// The page behind a Peek easing from its loading blur to its usual one, and back.
	public static let blurDuration: TimeInterval = 0.35
	public static let blur: Animation = .easeOut(duration: blurDuration)
}

extension AnyTransition {
	/// A Peek grows out of `anchor` (the clicked link, in the card's unit space) and shrinks back into it.
	///
	/// Without an anchor the card appears and disappears at once, as it did before links reported
	/// a position. Reduced motion keeps the anchor's meaning out of it and only crossfades.
	public static func browserPeekReveal(
		anchor: UnitPoint?,
		reduceMotion: Bool
	) -> AnyTransition {
		guard let anchor else { return .identity }
		if reduceMotion { return .opacity.animation(BrowserPeekMotion.fade) }

		return .asymmetric(
			insertion: .modifier(
				active: BrowserPeekRevealEffect(progress: 0, anchor: anchor),
				identity: BrowserPeekRevealEffect(progress: 1, anchor: anchor)
			)
			.animation(BrowserPeekMotion.open),
			removal: .modifier(
				active: BrowserPeekRevealEffect(progress: 0, anchor: anchor),
				identity: BrowserPeekRevealEffect(progress: 1, anchor: anchor)
			)
			.animation(BrowserPeekMotion.close)
		)
	}
}

extension View {
	/// A Peek's card under another Peek opened over it (DEV-1534): it recedes as the page behind
	/// the first Peek does, scaled back by `backgroundScale(in:)`, blurred `backgroundBlurRadius`
	/// and dimmed, and comes back as the Peek over it closes. Its engine page blurs its own layer
	/// (`browserSurfaceBlurRadius`), which this blur doesn't reach.
	public func browserPeekCovered(
		_ isCovered: Bool,
		reduceMotion: Bool
	) -> some View {
		modifier(BrowserPeekCovered(isCovered: isCovered, reduceMotion: reduceMotion))
	}
}

private struct BrowserPeekCovered: ViewModifier {
	let isCovered: Bool
	let reduceMotion: Bool

	func body(content: Content) -> some View {
		content
			.blur(radius: isCovered ? BrowserMetrics.Peek.backgroundBlurRadius : 0)
			.visualEffect { [isCovered, reduceMotion] effect, geometry in
				effect.scaleEffect(isCovered && !reduceMotion ? BrowserMetrics.Peek.backgroundScale(in: geometry.size) : 1)
			}
			.opacity(isCovered ? BrowserMetrics.Peek.backgroundOpacity : 1)
			.animation(reduceMotion ? BrowserPeekMotion.fade : BrowserPeekMotion.open, value: isCovered)
	}
}

extension View {
	/// A Peek's card closing where it is (DEV-1509): it shrinks back into `anchor`, the clicked
	/// link, as it grew out of it, fading and blurring a little (`dismissalBlurRadius`), while its
	/// page is still in it. The Peek's tab is freed only once it has gone
	/// (`BrowserPeekMotion.dismissalHold`). Without an anchor, or under Reduce Motion, it fades.
	public func browserPeekDismissal(
		isDismissed: Bool,
		anchor: UnitPoint?,
		reduceMotion: Bool
	) -> some View {
		modifier(BrowserPeekDismissal(isDismissed: isDismissed, anchor: anchor, reduceMotion: reduceMotion))
	}
}

private struct BrowserPeekDismissal: ViewModifier {
	let isDismissed: Bool
	let anchor: UnitPoint?
	let reduceMotion: Bool

	func body(content: Content) -> some View {
		let shrinks: Bool = anchor != nil && !reduceMotion
		content
			.blur(radius: isDismissed ? BrowserMetrics.Peek.dismissalBlurRadius : 0)
			.modifier(BrowserPeekRevealEffect(progress: isDismissed && shrinks ? 0 : 1, anchor: anchor ?? .center))
			.opacity(isDismissed && !shrinks ? 0 : 1)
			.animation(shrinks ? BrowserPeekMotion.close : BrowserPeekMotion.fade, value: isDismissed)
	}
}

private struct BrowserPeekRevealEffect: ViewModifier {
	private let progress: CGFloat
	private let anchor: UnitPoint

	// Built by a transition outside the main actor, as the memberwise initializer was.
	fileprivate nonisolated init(
		progress: CGFloat,
		anchor: UnitPoint
	) {
		self.progress = progress
		self.anchor = anchor
	}

	fileprivate func body(content: Content) -> some View {
		let scale = BrowserMetrics.Peek.originScale + (1 - BrowserMetrics.Peek.originScale) * progress
		content
			.scaleEffect(scale, anchor: anchor)

			// The card is solid well before it reaches full size.
			.opacity(min(1, progress * 2.5))
	}
}

// MARK: - Screen points

/// Converts screen points into the coordinate space of the view it backs (top-left origin).
@MainActor
public final class BrowserScreenPointConverter {
	fileprivate weak var view: NSView?

	public init() {}

	public func localPoint(fromScreen point: CGPoint) -> CGPoint? {
		guard let view, let window = view.window else { return nil }
		return view.convert(window.convertPoint(fromScreen: point), from: nil)
	}
}

/// A transparent view that lets `converter` map screen points into its frame.
public struct BrowserScreenPointProbe: NSViewRepresentable {
	private let converter: BrowserScreenPointConverter

	public init(converter: BrowserScreenPointConverter) {
		self.converter = converter
	}

	public func makeNSView(context: Context) -> NSView {
		let view = ProbeView()
		converter.view = view
		return view
	}

	public func updateNSView(
		_ view: NSView,
		context: Context
	) {
		converter.view = view
	}

	private final class ProbeView: NSView {
		fileprivate override var isFlipped: Bool { true }

		fileprivate override func hitTest(_ point: NSPoint) -> NSView? { nil }
	}
}

// MARK: - Controls

/// Peek's buttons, with a hint beside them on hover. Raised buttons, as a sheet's Close: a glassy
/// squircle with an inset fill that lightens when hovered and darkens when pressed (DEV-806), on a
/// solid backing so they read over any page. Their corners are a little rounder than other raised
/// controls', and the Peek card's match them.
public struct BrowserPeekControlStyle: ButtonStyle {
	private let hint: String

	public init(hint: String) {
		self.hint = hint
	}

	public func makeBody(configuration: Configuration) -> some View {
		BrowserPeekControl(configuration: configuration, hint: hint)
	}
}

private struct BrowserPeekControl: View {
	private typealias Metrics = BrowserMetrics.Peek.Control

	private let configuration: ButtonStyleConfiguration
	private let hint: String

	@Environment(\.isEnabled)
	private var isEnabled

	@Environment(\.isFocused)
	private var isFocused

	@Environment(\.accessibilityReduceMotion)
	private var reduceMotion

	@Environment(\.arxControlStateOverride)
	private var stateOverride

	@SwiftUI.State
	private var isHovered: Bool

	@SwiftUI.State
	private var showsHint: Bool

	@SwiftUI.State
	private var showsFocusRing: Bool

	fileprivate init(
		configuration: ButtonStyleConfiguration,
		hint: String
	) {
		self.configuration = configuration
		self.hint = hint
		self._isHovered = .init(initialValue: false)
		self._showsHint = .init(initialValue: false)
		self._showsFocusRing = .init(initialValue: false)
	}

	fileprivate var body: some View {
		let hovered: Bool = isEnabled && (stateOverride.isHovered ?? isHovered)
		let pressed: Bool = isEnabled && (stateOverride.isPressed ?? configuration.isPressed)
		let focused: Bool = isEnabled && (stateOverride.isFocused ?? (isFocused && showsFocusRing))
		let shape = RoundedRectangle(cornerRadius: Metrics.cornerRadius, style: .continuous)
		let fillShape = RoundedRectangle(
			cornerRadius: ArxRaisedPalette.insetRadius(tileRadius: Metrics.cornerRadius),
			style: .continuous
		)
		configuration.label
			.font(.system(size: Metrics.symbolSize, weight: .medium))
			.foregroundStyle(BrowserTheme.text.opacity(0.85))
			.frame(width: Metrics.size, height: Metrics.size)
			.background {
				if pressed {
					fillShape
						.fill(ArxRaisedPalette.itemPressedFill)
						.padding(ArxRaisedPalette.inset)
				} else if hovered {
					fillShape
						.fill(ArxRaisedPalette.itemHoverFill)
						.padding(ArxRaisedPalette.inset)
				}
			}
			.background { ArxGlassTile(cornerRadius: Metrics.cornerRadius, isHovered: hovered, isPressed: pressed) }
			.background(BrowserTheme.page, in: shape)
			.overlay {
				if focused {
					shape
						.inset(by: -ArxControlPalette.focusRingWidth / 2 - 1)
						.stroke(ArxControlPalette.focusRing, lineWidth: ArxControlPalette.focusRingWidth)
				}
			}
			.contentShape(.focusEffect, shape)
			.contentShape(shape)
			.opacity(isEnabled ? 1 : ArxControlPalette.disabledOpacity)
			.animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
			.animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)

			// Beside the button, never over it: the hint's trailing edge sits `hintSpacing` left of
			// the button's leading edge, however wide the hint is.
			.overlay(alignment: .trailing) {
				if showsHint {
					BrowserPeekHint(text: hint)
						.offset(x: -(Metrics.size + Metrics.hintSpacing))
						.transition(.opacity)
				}
			}
			.onHover { isHovered = $0 }
			.arxKeyboardFocusRing(isFocused: isFocused, showsRing: $showsFocusRing)
			.task(id: isHovered) {
				guard isHovered else {
					showsHint = false
					return
				}
				try? await Task.sleep(for: Metrics.hintDelay)
				guard !Task.isCancelled else { return }
				withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { showsHint = true }
			}
	}
}

private struct BrowserPeekHint: View {
	private let text: String

	fileprivate init(text: String) {
		self.text = text
	}

	fileprivate var body: some View {
		Text(text)
			.font(.system(size: 11, weight: .medium))
			.foregroundStyle(.white)
			.lineLimit(1)
			.fixedSize()
			.padding(.horizontal, 8)
			.padding(.vertical, 4)
			.background(.black.opacity(0.82), in: .capsule)
			.overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
			.browserShadow(.init(opacity: 0.25, radius: 6, y: 2))
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}
}
