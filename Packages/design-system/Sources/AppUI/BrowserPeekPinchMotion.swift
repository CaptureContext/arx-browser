import AppKit
import SwiftUI

// MARK: - Appearance

/// One pinch over a Peek drives everything that moves with it (29 Nov 2026): the card's page
/// window, its corners, its buttons and shadow, its scale and fade, and the page behind it, all
/// from the fingers' scale.
extension BrowserPeekPinch {
	/// How far the card has grown toward the tab's size: 0 at rest, 1 at `fullExpansionScale`.
	public static func expansion(scale: CGFloat) -> CGFloat {
		typealias Metrics = BrowserMetrics.Peek.Pinch
		return min(max((scale - 1) / (Metrics.fullExpansionScale - 1), 0), 1)
	}

	/// How far the page behind is back to itself: 0 at rest and above, 1 at `restoredScale` and
	/// below.
	public static func restoration(scale: CGFloat) -> CGFloat {
		typealias Metrics = BrowserMetrics.Peek.Pinch
		return min(max((1 - scale) / (1 - Metrics.restoredScale), 0), 1)
	}

	/// The card at the fingers' `scale`.
	///
	/// - Parameters:
	///   - cardPage: The card's page at rest, in the overlay, without its buttons.
	///   - expandedPage: Where the tab's page will be: the pane, or a Little Arx window.
	///   - reduceMotion: Reduce Motion keeps the card its size; it still fades.
	public static func appearance(
		cardPage: CGRect,
		expandedPage: CGRect,
		scale: CGFloat,
		reduceMotion: Bool = false
	) -> Appearance {
		typealias Metrics = BrowserMetrics.Peek.Pinch
		let expansion: CGFloat = reduceMotion ? 0 : Self.expansion(scale: scale)
		let chrome: CGFloat = 1 - min(expansion / Metrics.chromeFadeExpansion, 1)
		let corner: CGFloat = BrowserMetrics.Peek.cornerRadius
		+ (BrowserMetrics.PageCard.cornerRadius - BrowserMetrics.Peek.cornerRadius) * expansion

		return .init(
			expansion: expansion,
			pageWindow: cardPage.interpolated(to: expandedPage, by: expansion),
			cornerRadius: corner,
			chromeOpacity: Double(chrome),
			shadowOpacity: Double(1 - expansion),
			cardScale: reduceMotion || scale >= 1 ? 1 : max(scale, Metrics.minimumScale),
			cardOpacity: opacity(scale: scale)
		)
	}

	/// The width of the buttons beside the card's page, with the gap between them.
	public static var controlsWidth: CGFloat {
		BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
	}

	/// The card's frame, in the overlay, for its page at `page`: the page and the buttons beside it.
	public static func cardFrame(page: CGRect) -> CGRect {
		CGRect(x: page.minX, y: page.minY, width: page.width + controlsWidth, height: page.height)
	}

	/// The page behind the card at the fingers' `scale`: as far back as an open Peek puts it, and
	/// back to itself as the fingers close, reached at `restoredScale`, a little past where letting
	/// go closes the Peek, so the close has the last of it to finish. The blur clears faster than
	/// linearly near the end, so it doesn't snap into focus.
	public static func underlay(
		scale: CGFloat,
		reduceMotion: Bool = false
	) -> Underlay {
		let recede: CGFloat = 1 - restoration(scale: scale)
		return .init(
			recede: recede,
			scale: reduceMotion ? 1 : 1 - (1 - BrowserMetrics.Peek.backgroundScale) * recede,
			blurFraction: recede * recede,
			opacity: 1 - (1 - BrowserMetrics.Peek.backgroundOpacity) * Double(recede)
		)
	}

	/// The card's look at one moment of a pinch.
	public struct Appearance: Equatable, Sendable {
		/// 0 at rest, 1 at the tab's size.
		public var expansion: CGFloat

		/// Where the page is laid out, in the overlay, before `cardScale`: the card's own page at
		/// rest and as the fingers close, growing to the tab's as they part.
		public var pageWindow: CGRect
		public var cornerRadius: CGFloat

		/// The buttons beside the card: gone halfway to the tab's size.
		public var chromeOpacity: Double

		/// The card's shadow: gone at the tab's size, where the page card's own takes over.
		public var shadowOpacity: Double

		/// The whole card, about `pageWindow`'s centre, as the fingers close.
		public var cardScale: CGFloat
		public var cardOpacity: Double
	}

	/// The page behind the card at one moment of a pinch.
	public struct Underlay: Equatable, Sendable {
		/// 1 as far back as an open Peek puts it, 0 back to itself.
		public var recede: CGFloat

		/// In a pane large enough for `BrowserMetrics.Peek.backgroundScale`; `scale(in:)` gives
		/// it in a pane of any size.
		public var scale: CGFloat

		/// Of its blur radius.
		public var blurFraction: CGFloat
		public var opacity: Double

		/// The scale in a pane of `size` (DEV-1528): as far back as the spread of the page's blur
		/// needs there (`BrowserMetrics.Peek.backgroundScale(in:)`), times how far back it is now.
		/// At its own size, or under Reduce Motion, it's 1.
		public nonisolated func scale(in size: CGSize) -> CGFloat {
			guard scale < 1 else { return 1 }
			return 1 - (1 - BrowserMetrics.Peek.backgroundScale(in: size)) * recede
		}
	}
}

extension CGRect {
	fileprivate func interpolated(
		to other: CGRect,
		by progress: CGFloat
	) -> CGRect {
		CGRect(
			x: minX + (other.minX - minX) * progress,
			y: minY + (other.minY - minY) * progress,
			width: width + (other.width - width) * progress,
			height: height + (other.height - height) * progress
		)
	}
}

// MARK: - Settling

/// The spring a card settles on once the fingers lift: critically damped, so the card never
/// overshoots the tab's size or its place, and starting at the fingers' speed, so a flick carries
/// on and a catch mid-way doesn't jump. A flick faster than arriving needs is held to arriving.
public enum BrowserPeekPinchSpring {
	/// Where the spring is `elapsed` seconds after it set out from `start` toward `target` moving
	/// at `velocity` a second, and how fast it's going there.
	public static func step(
		from start: CGFloat,
		to target: CGFloat,
		velocity: CGFloat,
		elapsed: TimeInterval
	) -> (value: CGFloat, velocity: CGFloat) {
		let omega: CGFloat = 2 * .pi / CGFloat(BrowserMetrics.Peek.Pinch.settleResponse)
		let time = CGFloat(max(elapsed, 0))
		let offset: CGFloat = start - target

		// A flick toward the target faster than the spring would carry it there passes it once:
		// it's held to the speed that just arrives.
		let isToward: Bool = offset * velocity < 0
		let velocity: CGFloat = isToward && abs(velocity) > omega * abs(offset) ? -omega * offset : velocity
		let decay: CGFloat = exp(-omega * time)
		let rate: CGFloat = velocity + omega * offset
		return (
			value: target + (offset + rate * time) * decay,
			velocity: (velocity - omega * rate * time) * decay
		)
	}

	/// Whether a spring at `value` moving at `velocity` has landed on `target`: within about half
	/// a point of a card and barely moving.
	public static func hasLanded(
		_ value: CGFloat,
		on target: CGFloat,
		velocity: CGFloat
	) -> Bool {
		abs(value - target) < 0.001 && abs(velocity) < 0.02
	}
}

// MARK: - Motion

/// The fingers' scale over a window's Peek, which the pinch and its spring set on every frame.
///
/// Only small leaf modifiers read `scale`: the card's frame, its corners and shadow, its
/// buttons, its scale and fade, and the page behind it (`browserRecedesBehindPeek`), so a frame
/// of the pinch renders those modifiers alone, as the Library's slide does
/// (`SidebarLibraryMotion`). Apart, the card's frame, and so its page, follows the fingers and is
/// laid out again on every frame, as `ARX_PAGE_LIVE_RESIZE` lays the Library's page out, since
/// the page ends at the tab's size; together, the card only scales, since it ends with no page.
@MainActor
@Observable
public final class BrowserPeekPinchMotion {
	/// 1 at rest. Read only where the pinch is drawn: whatever reads it runs on every frame.
	public private(set) var scale: CGFloat

	/// `scale`, for handlers, without following every frame.
	@ObservationIgnored
	public private(set) var untrackedScale: CGFloat

	/// The Peek whose card the motion is on, set as its pinch moves the card: it changes at most
	/// once a pinch, so cards may read it.
	public private(set) var ownerID: UUID?

	/// Called with every new scale, for what follows the pinch outside SwiftUI: the page behind's
	/// own blur (`BrowserSurfaceBlurFader`).
	@ObservationIgnored
	public var didStep: (@MainActor (CGFloat) -> Void)?

	@ObservationIgnored
	private var settle: Settle?

	@ObservationIgnored
	private weak var clock: NSView?

	@ObservationIgnored
	private var link: CADisplayLink?

	public init(scale: CGFloat = 1) {
		self.scale = scale
		self.untrackedScale = scale
	}

	/// Whether the page behind `peekID`'s Peek follows this motion: only the pinched Peek's own
	/// does (DEV-1536). One that names no Peek follows any.
	public func follows(_ peekID: UUID?) -> Bool {
		peekID == nil || ownerID == peekID
	}

	/// Whether a spring is moving the card.
	public var isSettling: Bool { settle != nil }

	/// Moves the card to `scale` under the fingers of `owner`'s pinch.
	public func track(
		_ scale: CGFloat,
		owner: UUID
	) {
		stopSettling()
		if ownerID != owner { ownerID = owner }
		move(to: scale)
	}

	/// Settles the card on `target` from where it is, starting at `velocity` in scale a second.
	/// `landed` runs once it's there; a pinch that catches it first drops it. The spring runs on
	/// the clock's display link (`attachClock(_:)`); without one in a window it lands at once.
	public func settle(
		to target: CGFloat,
		velocity: CGFloat = 0,
		landed: (@MainActor () -> Void)? = nil
	) {
		stopSettling()
		let isThere = BrowserPeekPinchSpring.hasLanded(untrackedScale, on: target, velocity: velocity)
		guard !isThere, let clock, clock.window != nil else {
			finish(at: target)
			landed?()
			return
		}

		settle = .init(start: untrackedScale, target: target, velocity: velocity, landed: landed)
		let link = clock.displayLink(target: self, selector: #selector(stepSettle(_:)))
		link.add(to: .main, forMode: .common)
		self.link = link
	}

	/// Sets a spring out toward `target` that only `stepSettle(at:)` moves, for tests, which have
	/// no display.
	public func settleByHand(
		to target: CGFloat,
		velocity: CGFloat = 0,
		landed: (@MainActor () -> Void)? = nil
	) {
		stopSettling()
		settle = .init(start: untrackedScale, target: target, velocity: velocity, landed: landed)
	}

	/// Stops the spring where the card is now, as fingers touching down catch it, and says where
	/// that is: the scale a new pinch starts from. Caught at touch-down, not at the first
	/// movement, so the card never moves on under resting fingers and then jumps back.
	public func catchSettle() -> CGFloat {
		stopSettling()
		return untrackedScale
	}

	/// Puts the card back at rest at once, as when `owner`'s Peek has gone; nil for any.
	public func reset(owner: UUID? = nil) {
		guard owner == nil || owner == ownerID else { return }

		stopSettling()
		if ownerID != nil { ownerID = nil }
		finish(at: 1)
	}

	/// The view whose display the spring follows: the card's pinch tracker.
	public func attachClock(_ view: NSView) {
		if clock !== view { clock = view }
	}

	/// One frame of the spring at `time`, in seconds.
	public func stepSettle(at time: CFTimeInterval) {
		guard var settle else { return }

		let startTime: CFTimeInterval = settle.startTime ?? time
		settle.startTime = startTime
		let step = BrowserPeekPinchSpring.step(
			from: settle.start,
			to: settle.target,
			velocity: settle.velocity,
			elapsed: time - startTime
		)
		if BrowserPeekPinchSpring.hasLanded(step.value, on: settle.target, velocity: step.velocity) {
			stopSettling()
			finish(at: settle.target)
			settle.landed?()
			return
		}

		self.settle = settle
		move(to: step.value)
	}

	@objc
	private func stepSettle(_ link: CADisplayLink) {
		stepSettle(at: link.targetTimestamp)
	}

	private func move(to scale: CGFloat) {
		guard untrackedScale != scale else { return }

		untrackedScale = scale
		self.scale = scale
		didStep?(scale)
	}

	/// At rest at `target`.
	private func finish(at target: CGFloat) {
		move(to: target)
	}

	private func stopSettling() {
		link?.invalidate()
		link = nil
		settle = nil
	}

	private struct Settle {
		var start: CGFloat
		var target: CGFloat
		var velocity: CGFloat
		var startTime: CFTimeInterval?
		var landed: (@MainActor () -> Void)?

		init(
			start: CGFloat,
			target: CGFloat,
			velocity: CGFloat,
			landed: (@MainActor () -> Void)?
		) {
			self.start = start
			self.target = target
			self.velocity = velocity
			self.startTime = nil
			self.landed = landed
		}
	}
}

// MARK: - Card

/// Where a Peek's card is, for the leaf modifiers that draw its pinch: its page at rest and the
/// tab's page it grows to, in the overlay.
public struct BrowserPeekCardGeometry: Equatable {
	public var motion: BrowserPeekPinchMotion?
	public var cardPage: CGRect
	public var expandedPage: CGRect

	/// The card has handed its page to the tab it became: it shows no ground, so the page now in
	/// the pane under it shows through until the card goes.
	public var isHandingOver: Bool
	public var reduceMotion: Bool

	public init(
		motion: BrowserPeekPinchMotion?,
		cardPage: CGRect,
		expandedPage: CGRect,
		isHandingOver: Bool = false,
		reduceMotion: Bool = false
	) {
		self.motion = motion
		self.cardPage = cardPage
		self.expandedPage = expandedPage
		self.isHandingOver = isHandingOver
		self.reduceMotion = reduceMotion
	}

	public static func == (
		lhs: Self,
		rhs: Self
	) -> Bool {
		lhs.motion === rhs.motion
		&& lhs.cardPage == rhs.cardPage
		&& lhs.expandedPage == rhs.expandedPage
		&& lhs.isHandingOver == rhs.isHandingOver
		&& lhs.reduceMotion == rhs.reduceMotion
	}

	/// The card at the motion's scale now.
	@MainActor
	public var appearance: BrowserPeekPinch.Appearance {
		BrowserPeekPinch.appearance(
			cardPage: cardPage,
			expandedPage: expandedPage,
			scale: motion?.scale ?? 1,
			reduceMotion: reduceMotion
		)
	}
}

extension EnvironmentValues {
	/// The card a Peek's page is drawn in; nil draws it as it rests.
	@Entry
	public var browserPeekCardGeometry: BrowserPeekCardGeometry? = nil

	/// The window's pinch over its Peek, which the page behind follows.
	@Entry
	public var browserPeekPinchMotion: BrowserPeekPinchMotion? = nil

	/// The page behind a Peek comes back at once, as the Peek hands its page to the tab it became
	/// under its card, rather than with the close's spring.
	@Entry
	public var browserPeekRecedeEndsAtOnce: Bool = false
}

extension View {
	/// Lays a Peek's card out at the frame its pinch gives it: its page window and the buttons
	/// beside it, in the overlay. Apart, it follows the fingers, so the page is laid out again
	/// at each width on its way to the tab's; at rest and together, it's the card's own.
	public func browserPeekCardFrame() -> some View {
		modifier(BrowserPeekCardFrame())
	}

	/// Draws a Peek's page with the corners, outline, ground and shadow its pinch gives it.
	public func browserPeekPageWindow() -> some View {
		modifier(BrowserPeekPageWindow())
	}

	/// Fades a Peek's buttons as the card grows to the tab's size.
	public func browserPeekControlsFollowPage() -> some View {
		modifier(BrowserPeekControlsFollow())
	}

	/// Scales and fades a Peek's whole card as its pinch closes.
	public func browserPeekCardScale() -> some View {
		modifier(BrowserPeekCardScale())
	}
}

private struct BrowserPeekPageWindow: ViewModifier {
	@Environment(\.browserPeekCardGeometry)
	private var geometry

	fileprivate func body(content: Content) -> some View {
		let _ = RenderTrace.body("BrowserPeekPageWindow")
		let appearance = geometry?.appearance
		let radius: CGFloat = appearance?.cornerRadius ?? BrowserMetrics.Peek.cornerRadius
		let isHandingOver: Bool = geometry?.isHandingOver == true
		let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
		content
			.clipShape(shape)
			.overlay {
				shape
					.strokeBorder(BrowserTheme.pageBorder, lineWidth: BrowserMetrics.PageCard.borderWidth)
					.opacity(isHandingOver ? 0 : 1)
					.allowsHitTesting(false)
			}
			// Only the shadow: the page's own ground is glass, which a solid fill here would turn
			// gray (12 Dec 2026, Max: a fresh Peek "still looks hella gray"; nothing under a page
			// is a solid colour).
			.background {
				if !isHandingOver {
					BrowserCardShadow(shape: shape, shadow: BrowserMetrics.Peek.shadow.scaled(by: appearance?.shadowOpacity ?? 1))
				}
			}
	}
}

private struct BrowserPeekControlsFollow: ViewModifier {
	@Environment(\.browserPeekCardGeometry)
	private var geometry

	fileprivate func body(content: Content) -> some View {
		let _ = RenderTrace.body("BrowserPeekControlsFollow")
		let appearance = geometry?.appearance
		content
			.opacity(appearance?.chromeOpacity ?? 1)
			.allowsHitTesting((appearance?.chromeOpacity ?? 1) > 0.5)
	}
}

private struct BrowserPeekCardScale: ViewModifier {
	@Environment(\.browserPeekCardGeometry)
	private var geometry

	fileprivate func body(content: Content) -> some View {
		let _ = RenderTrace.body("BrowserPeekCardScale")
		let appearance = geometry?.appearance
		// About the page's centre, in the card's frame, which has the buttons beside the page.
		let anchor: UnitPoint = appearance.map { appearance in
			let page = appearance.pageWindow
			let width: CGFloat = page.width + BrowserPeekPinch.controlsWidth
			guard width > 0 else { return .center }

			return UnitPoint(x: page.width / 2 / width, y: 0.5)
		} ?? .center
		content
			.scaleEffect(appearance?.cardScale ?? 1, anchor: anchor)

			// Fading isn't motion: it stays under Reduce Motion.
			.opacity(appearance?.cardOpacity ?? 1)
	}
}

/// The card's frame from its pinch: what `BrowserPeekPinch.cardFrame` says, read here so a frame
/// of the pinch lays out this card again and renders nothing above it.
private struct BrowserPeekCardFrame: ViewModifier {
	@Environment(\.browserPeekCardGeometry)
	private var geometry

	fileprivate func body(content: Content) -> some View {
		let _ = RenderTrace.body("BrowserPeekCardFrame")
		let frame: CGRect = geometry.map { geometry in
			BrowserPeekPinch.cardFrame(page: geometry.appearance.pageWindow)
		} ?? .zero
		content
			.frame(width: frame.width, height: frame.height)
			.position(x: frame.midX, y: frame.midY)
	}
}

extension BrowserShadow {
	fileprivate func scaled(by fraction: Double) -> Self {
		.init(opacity: opacity * fraction, radius: radius, y: y)
	}
}
