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

		/// What of the page shows, in the overlay, before `cardScale`.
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
		public var scale: CGFloat

		/// Of its blur radius.
		public var blurFraction: CGFloat
		public var opacity: Double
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
/// Only small leaf modifiers read `scale`: the card's page window, its buttons, its scale and
/// fade, and the page behind it (`browserRecedesBehindPeek`). What's laid out above them reads
/// `layout`, which changes at most twice a pinch, so a frame of the pinch renders those
/// modifiers alone, as the Library's slide does (`SidebarLibraryMotion`).
@MainActor
@Observable
public final class BrowserPeekPinchMotion {
	/// The size the card's page is laid out at.
	public enum Layout: Equatable, Sendable {
		/// The card's own.
		case rest

		/// The tab's: from the first movement apart until the card is back at rest, the page is
		/// laid out at the size it will have as a tab, where it will be, and the card is a window
		/// onto it that grows. It's resized once as that starts and once if it springs back, never
		/// on a frame between.
		case expanded
	}

	/// 1 at rest. Read only where the pinch is drawn: whatever reads it runs on every frame.
	public private(set) var scale: CGFloat

	public private(set) var layout: Layout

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
		self.layout = scale > 1 ? .expanded : .rest
		self.untrackedScale = scale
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
		if scale > 1, layout != .expanded { layout = .expanded }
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

	/// At rest at `target`: back at 1, the page goes back to the card's size.
	private func finish(at target: CGFloat) {
		move(to: target)
		if target == 1, layout != .rest { layout = .rest }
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

/// Where a Peek's card is, for the leaf modifiers that draw its pinch: its page at rest, the
/// tab's page it grows to, and where its page is laid out now, all in the overlay.
public struct BrowserPeekCardGeometry: Equatable {
	public var motion: BrowserPeekPinchMotion?
	public var cardPage: CGRect
	public var expandedPage: CGRect
	public var layoutPage: CGRect

	/// The card has handed its page to the tab it became: it shows no ground, so the page now in
	/// the pane under it shows through until the card goes.
	public var isHandingOver: Bool
	public var reduceMotion: Bool

	public init(
		motion: BrowserPeekPinchMotion?,
		cardPage: CGRect,
		expandedPage: CGRect,
		layoutPage: CGRect,
		isHandingOver: Bool = false,
		reduceMotion: Bool = false
	) {
		self.motion = motion
		self.cardPage = cardPage
		self.expandedPage = expandedPage
		self.layoutPage = layoutPage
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
		&& lhs.layoutPage == rhs.layoutPage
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
	/// Draws a Peek's page as the window onto it its pinch shows: clipped, outlined, grounded and
	/// shadowed at `browserPeekCardGeometry`'s page window, with the corners it has there.
	public func browserPeekPageWindow() -> some View {
		modifier(BrowserPeekPageWindow())
	}

	/// Keeps a Peek's buttons beside its page window, fading as the card grows to the tab's size.
	public func browserPeekControlsFollowPage() -> some View {
		modifier(BrowserPeekControlsFollow())
	}

	/// Scales and fades a Peek's whole card as its pinch closes.
	public func browserPeekCardScale() -> some View {
		modifier(BrowserPeekCardScale())
	}
}

/// A rounded rectangle at `rect` inside the shape's frame, or filling it.
private struct BrowserPeekWindowShape: Shape {
	fileprivate let rect: CGRect?
	fileprivate let cornerRadius: CGFloat

	fileprivate func path(in bounds: CGRect) -> Path {
		RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect ?? bounds)
	}
}

private struct BrowserPeekPageWindow: ViewModifier {
	@Environment(\.browserPeekCardGeometry)
	private var geometry

	fileprivate func body(content: Content) -> some View {
		let _ = RenderTrace.body("BrowserPeekPageWindow")
		let appearance = geometry?.appearance
		let window: CGRect? = geometry.flatMap { geometry in
			appearance.map { $0.pageWindow.offsetBy(dx: -geometry.layoutPage.minX, dy: -geometry.layoutPage.minY) }
		}
		let radius: CGFloat = appearance?.cornerRadius ?? BrowserMetrics.Peek.cornerRadius
		let isHandingOver: Bool = geometry?.isHandingOver == true
		let shape = BrowserPeekWindowShape(rect: window, cornerRadius: radius)
		content
			.clipShape(shape)
			.overlay {
				// Inset by half its width, as `strokeBorder` draws it.
				BrowserPeekWindowShape(
					rect: window?.insetBy(dx: BrowserMetrics.PageCard.borderWidth / 2, dy: BrowserMetrics.PageCard.borderWidth / 2),
					cornerRadius: radius
				)
				.stroke(BrowserTheme.pageBorder, lineWidth: BrowserMetrics.PageCard.borderWidth)
				.padding(window == nil ? BrowserMetrics.PageCard.borderWidth / 2 : 0)
				.opacity(isHandingOver ? 0 : 1)
				.allowsHitTesting(false)
			}
			.background {
				if !isHandingOver {
					shape
						.fill(BrowserTheme.page)
						.browserShadow(BrowserMetrics.Peek.shadow.scaled(by: appearance?.shadowOpacity ?? 1))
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
		let shift: CGFloat = geometry.flatMap { geometry in
			appearance.map { $0.pageWindow.maxX - geometry.layoutPage.maxX }
		} ?? 0
		let top: CGFloat = geometry.flatMap { geometry in
			appearance.map { $0.pageWindow.minY - geometry.layoutPage.minY }
		} ?? 0
		content
			.offset(x: shift, y: top)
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
		let anchor: UnitPoint = geometry.flatMap { geometry in
			appearance.map { appearance in
				// The card's frame: its page and the buttons beside it.
				let frame = geometry.layoutPage
				let width: CGFloat = frame.width + BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
				guard width > 0, frame.height > 0 else { return .center }

				return UnitPoint(
					x: (appearance.pageWindow.midX - frame.minX) / width,
					y: (appearance.pageWindow.midY - frame.minY) / frame.height
				)
			}
		} ?? .center
		content
			.scaleEffect(appearance?.cardScale ?? 1, anchor: anchor)

			// Fading isn't motion: it stays under Reduce Motion.
			.opacity(appearance?.cardOpacity ?? 1)
	}
}

extension BrowserShadow {
	fileprivate func scaled(by fraction: Double) -> Self {
		.init(opacity: opacity * fraction, radius: radius, y: y)
	}
}
