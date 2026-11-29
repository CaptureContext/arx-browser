import AppKit
import SwiftUI

// MARK: - Model

/// A trackpad pinch over a Peek (DEV-1425): fingers apart grow the card toward the pane it's
/// over and open it as a tab, fingers together shrink and fade it and close it. Each direction
/// has its own feature flag; a pinch whose direction is off stays the page's own zoom.
///
/// The gesture's first movement decides whose it is. A pinch that starts in a direction that's
/// on belongs to the Peek until the fingers lift, and a pinch that starts in one that's off
/// belongs to the page, whichever way it goes afterwards.
public struct BrowserPeekPinch: Equatable, Sendable {
	public enum Phase: Equatable, Sendable {
		case idle

		/// The fingers are down and haven't moved either way yet.
		case undecided

		/// The Peek has the pinch.
		case tracking

		/// The page has the pinch.
		case passing
	}

	/// What a pinch the Peek had comes to when the fingers lift.
	public enum Outcome: Equatable, Sendable {
		/// Open as a tab, as the button beside the card.
		case expand

		/// Close, as the Close button.
		case dismiss
		case springBack
	}

	public private(set) var phase: Phase

	/// How far apart the fingers are against where they started: above 1 apart, below 1 together.
	public private(set) var scale: CGFloat

	/// How fast `scale` was changing at the last movement, a second.
	public private(set) var velocity: CGFloat
	private var allowsExpand: Bool
	private var allowsDismiss: Bool
	private var lastTime: TimeInterval

	public init() {
		self.phase = .idle
		self.scale = 1
		self.velocity = 0
		self.allowsExpand = false
		self.allowsDismiss = false
		self.lastTime = 0
	}

	/// The fingers touched down over the card, with the card at `scale`: 1 at rest, elsewhere
	/// while it settles. A pinch that catches a settling card is the Peek's from its first
	/// movement, whichever way it goes, so the page never zooms under a card in motion.
	public mutating func began(
		allowsExpand: Bool,
		allowsDismiss: Bool,
		from scale: CGFloat = 1,
		at time: TimeInterval
	) {
		self = .init()
		self.allowsExpand = allowsExpand
		self.allowsDismiss = allowsDismiss
		self.lastTime = time
		self.scale = scale
		if !(allowsExpand || allowsDismiss) {
			self.phase = .passing
		} else {
			self.phase = scale == 1 ? .undecided : .tracking
		}
	}

	/// The fingers moved by `magnification`, AppKit's change in scale. Returns whether the Peek
	/// takes the movement, which then doesn't reach the page.
	public mutating func changed(
		magnification: CGFloat,
		at time: TimeInterval
	) -> Bool {
		if phase == .undecided {
			guard magnification != 0 else { return false }

			let isAllowed = magnification > 0 ? allowsExpand : allowsDismiss
			phase = isAllowed ? .tracking : .passing
		}
		guard phase == .tracking else { return false }

		typealias Metrics = BrowserMetrics.Peek.Pinch
		var next = scale * (1 + magnification)
		if !allowsExpand { next = min(next, max(scale, 1)) }
		if !allowsDismiss { next = max(next, min(scale, 1)) }
		next = min(max(next, Metrics.minimumScale), Metrics.maximumScale)

		let elapsed = max(time - lastTime, 1.0 / 240)
		velocity = (next - scale) / elapsed
		scale = next
		lastTime = time
		return true
	}

	/// The fingers lifted at `time`, or the gesture was cancelled. `nil` for a pinch the Peek
	/// didn't have. The scale stays where the fingers left it, for the card to settle from.
	///
	/// Fingers that rested before lifting aren't flicking: their last movement's speed counts only
	/// within `flickWindow` of it.
	public mutating func ended(
		isCancelled: Bool,
		at time: TimeInterval
	) -> Outcome? {
		defer { phase = .idle }
		guard phase == .tracking else { return nil }
		guard !isCancelled else { return .springBack }

		if time - lastTime > BrowserMetrics.Peek.Pinch.flickWindow { velocity = 0 }
		return Self.outcome(scale: scale, velocity: velocity)
	}

	/// What letting go at `scale`, moving at `velocity`, comes to.
	public static func outcome(
		scale: CGFloat,
		velocity: CGFloat
	) -> Outcome {
		typealias Metrics = BrowserMetrics.Peek.Pinch
		if scale >= Metrics.expandThreshold { return .expand }
		if scale >= Metrics.flickMinimumScale, velocity >= Metrics.expandFlickVelocity { return .expand }
		if scale <= Metrics.dismissThreshold { return .dismiss }
		return .springBack
	}

	/// The card's opacity for the fingers' `scale`: it fades as they close, down to
	/// `fadedOpacity` where letting go closes it.
	public static func opacity(scale: CGFloat) -> Double {
		typealias Metrics = BrowserMetrics.Peek.Pinch
		guard scale < 1 else { return 1 }

		let progress = min((1 - scale) / (1 - Metrics.dismissThreshold), 1)
		return 1 - (1 - Metrics.fadedOpacity) * Double(progress)
	}
}

extension BrowserMetrics.Peek {
	/// A pinch over the card (DEV-1425), in the fingers' scale: 1 where they started.
	public enum Pinch {
		/// Let go at or past this, the card opens as a tab.
		public static let expandThreshold: CGFloat = 1.15

		/// A flick apart this fast, in scale a second, opens it from `flickMinimumScale` on.
		public static let expandFlickVelocity: CGFloat = 1
		public static let flickMinimumScale: CGFloat = 1.03

		/// A flick counts when the fingers lift within this long of their last movement.
		public static let flickWindow: TimeInterval = 0.1

		/// Where the card has reached the pane it's over.
		public static let fullExpansionScale: CGFloat = 1.3

		/// Let go at or below this, the card closes.
		public static let dismissThreshold: CGFloat = 0.8

		/// Here the page behind is back at its own size and sharp: a little past
		/// `dismissThreshold`, so the close still has the last of it to do (29 Nov 2026).
		public static let restoredScale: CGFloat = 0.7

		/// The buttons beside the card are gone by this much of the way to the tab's size.
		public static let chromeFadeExpansion: CGFloat = 0.5

		/// The settling spring's response, in seconds: critically damped.
		public static let settleResponse: TimeInterval = 0.32

		/// The card's opacity at `dismissThreshold` and beyond.
		public static let fadedOpacity: Double = 0.35

		/// The fingers' scale is followed no further than these.
		public static let minimumScale: CGFloat = 0.5
		public static let maximumScale: CGFloat = 1.6
	}

	/// The card's frame, buttons included, when its page fills the pane it was opened from, as
	/// the tab it becomes does.
	public static func expandedFrame(inPane pane: CGRect) -> CGRect {
		CGRect(
			x: pane.minX,
			y: pane.minY,
			width: pane.width + Control.size + controlsSpacing,
			height: pane.height
		)
	}
}

// MARK: - Tracking

/// Follows a trackpad pinch over the view it backs, in its window, and moves `motion` with the
/// fingers; when they lift, it says what the pinch comes to. Placed behind a Peek's card. Its
/// view is also the clock the card's settling spring runs on.
///
/// The page under the card hears every pinch begin and end. Between them the movements of a pinch
/// the Peek has stop here, so the page doesn't zoom as well; a pinch the Peek doesn't have, with
/// both feature flags off or in a direction that's off, reaches the page untouched.
public struct BrowserPeekPinchTracker: NSViewRepresentable {
	private let peekID: UUID
	private let motion: BrowserPeekPinchMotion
	private let isEnabled: Bool
	private let allows: @MainActor () -> (expand: Bool, dismiss: Bool)
	private let ended: @MainActor (BrowserPeekPinch.Outcome, CGFloat) -> Void

	/// - Parameters:
	///   - peekID: The Peek whose card it backs.
	///   - motion: The window's pinch motion, which the fingers move.
	///   - isEnabled: Whether the card takes pinches now; a Peek that's closing doesn't.
	///   - allows: Which directions are on, read as each pinch begins.
	///   - ended: What the pinch comes to as the fingers lift, with their speed in scale a second.
	public init(
		peekID: UUID,
		motion: BrowserPeekPinchMotion,
		isEnabled: Bool,
		allows: @escaping @MainActor () -> (expand: Bool, dismiss: Bool),
		ended: @escaping @MainActor (BrowserPeekPinch.Outcome, CGFloat) -> Void
	) {
		self.peekID = peekID
		self.motion = motion
		self.isEnabled = isEnabled
		self.allows = allows
		self.ended = ended
	}

	public func makeNSView(context: Context) -> TrackerView {
		TrackerView()
	}

	public func updateNSView(
		_ view: TrackerView,
		context: Context
	) {
		view.peekID = peekID
		view.motion = motion
		view.isEnabled = isEnabled
		view.allows = allows
		view.ended = ended
		motion.attachClock(view)
	}

	public static func dismantleNSView(
		_ view: TrackerView,
		coordinator: ()
	) {
		view.stop()
	}

	public final class TrackerView: NSView {
		internal var peekID: UUID = UUID()
		internal var motion: BrowserPeekPinchMotion?
		internal var isEnabled: Bool = true
		internal var allows: @MainActor () -> (expand: Bool, dismiss: Bool) = { (false, false) }
		internal var ended: @MainActor (BrowserPeekPinch.Outcome, CGFloat) -> Void = { _, _ in }

		private var monitor: Any?
		private var pinch: BrowserPeekPinch = .init()

		public override func hitTest(_ point: NSPoint) -> NSView? { nil }

		public override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			stop()
			guard window != nil else { return }

			motion?.attachClock(self)
			monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
				MainActor.assumeIsolated { self?.consumes(event) == true } ? nil : event
			}
		}

		fileprivate func stop() {
			if let monitor { NSEvent.removeMonitor(monitor) }
			monitor = nil
		}

		/// Whether the Peek takes `event`, which then doesn't reach the page.
		private func consumes(_ event: NSEvent) -> Bool {
			guard event.window === window else { return false }

			return handle(
				phase: event.phase,
				magnification: event.magnification,
				locationInWindow: event.locationInWindow,
				timestamp: event.timestamp
			)
		}

		/// One step of a pinch, as `consumes(_:)` reads it from an event.
		internal func handle(
			phase: NSEvent.Phase,
			magnification: CGFloat,
			locationInWindow: NSPoint,
			timestamp: TimeInterval
		) -> Bool {
			if phase.contains(.began) {
				pinch = .init()
				guard isEnabled, bounds.contains(convert(locationInWindow, from: nil)) else { return false }

				// A card still settling from this Peek's last pinch is caught where it is, as the
				// fingers touch down, when the Peek takes the pinch.
				let allowed = allows()
				let takesPinch: Bool = allowed.expand || allowed.dismiss
				let start: CGFloat = motion?.ownerID == peekID && takesPinch ? motion?.catchSettle() ?? 1 : 1
				pinch.began(allowsExpand: allowed.expand, allowsDismiss: allowed.dismiss, from: start, at: timestamp)
				return false
			}
			if phase.contains(.ended) || phase.contains(.cancelled) {
				let isCancelled = phase.contains(.cancelled) || !isEnabled
				if let outcome = pinch.ended(isCancelled: isCancelled, at: timestamp) { ended(outcome, pinch.velocity) }
				return false
			}
			guard isEnabled, pinch.changed(magnification: magnification, at: timestamp) else { return false }

			motion?.track(pinch.scale, owner: peekID)
			return true
		}
	}
}
