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

	/// The fingers touched down over the card.
	public mutating func began(
		allowsExpand: Bool,
		allowsDismiss: Bool,
		at time: TimeInterval
	) {
		self = .init()
		self.allowsExpand = allowsExpand
		self.allowsDismiss = allowsDismiss
		self.lastTime = time
		self.phase = allowsExpand || allowsDismiss ? .undecided : .passing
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
		if !allowsExpand { next = min(next, 1) }
		if !allowsDismiss { next = max(next, 1) }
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

	/// The card's frame for the fingers' `scale`: toward `expanded`, the pane it would fill as a
	/// tab, as they part, and smaller about its own centre as they close.
	public static func frame(
		card: CGRect,
		expanded: CGRect,
		scale: CGFloat
	) -> CGRect {
		typealias Metrics = BrowserMetrics.Peek.Pinch
		if scale >= 1 {
			let progress = min((scale - 1) / (Metrics.fullExpansionScale - 1), 1)
			return CGRect(
				x: card.minX + (expanded.minX - card.minX) * progress,
				y: card.minY + (expanded.minY - card.minY) * progress,
				width: card.width + (expanded.width - card.width) * progress,
				height: card.height + (expanded.height - card.height) * progress
			)
		}

		let shrink = max(scale, Metrics.minimumScale)
		let size = CGSize(width: card.width * shrink, height: card.height * shrink)
		return CGRect(
			x: card.midX - size.width / 2,
			y: card.midY - size.height / 2,
			width: size.width,
			height: size.height
		)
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

extension BrowserPeekMotion {
	/// The card going back to its place after a pinch let go early, or on to the pane's size after
	/// one that opens it as a tab.
	public static let pinchSettle: Animation = .spring(duration: 0.3, bounce: 0.12)
}

// MARK: - Tracking

/// Follows a trackpad pinch over the view it backs, in its window, and reports the fingers' scale
/// and, when they lift, what the pinch comes to. Placed behind a Peek's card.
///
/// The page under the card hears every pinch begin and end. Between them the movements of a pinch
/// the Peek has stop here, so the page doesn't zoom as well; a pinch the Peek doesn't have, with
/// both feature flags off or in a direction that's off, reaches the page untouched.
public struct BrowserPeekPinchTracker: NSViewRepresentable {
	private let isEnabled: Bool
	private let allows: @MainActor () -> (expand: Bool, dismiss: Bool)
	private let changed: @MainActor (CGFloat) -> Void
	private let ended: @MainActor (BrowserPeekPinch.Outcome) -> Void

	/// - Parameters:
	///   - isEnabled: Whether the card takes pinches now; a Peek that's closing doesn't.
	///   - allows: Which directions are on, read as each pinch begins.
	///   - changed: The fingers' scale, as they move.
	///   - ended: What the pinch comes to, as they lift.
	public init(
		isEnabled: Bool,
		allows: @escaping @MainActor () -> (expand: Bool, dismiss: Bool),
		changed: @escaping @MainActor (CGFloat) -> Void,
		ended: @escaping @MainActor (BrowserPeekPinch.Outcome) -> Void
	) {
		self.isEnabled = isEnabled
		self.allows = allows
		self.changed = changed
		self.ended = ended
	}

	public func makeNSView(context: Context) -> TrackerView {
		TrackerView()
	}

	public func updateNSView(
		_ view: TrackerView,
		context: Context
	) {
		view.isEnabled = isEnabled
		view.allows = allows
		view.changed = changed
		view.ended = ended
	}

	public static func dismantleNSView(
		_ view: TrackerView,
		coordinator: ()
	) {
		view.stop()
	}

	public final class TrackerView: NSView {
		internal var isEnabled: Bool = true
		internal var allows: @MainActor () -> (expand: Bool, dismiss: Bool) = { (false, false) }
		internal var changed: @MainActor (CGFloat) -> Void = { _ in }
		internal var ended: @MainActor (BrowserPeekPinch.Outcome) -> Void = { _ in }

		private var monitor: Any?
		private var pinch: BrowserPeekPinch = .init()

		public override func hitTest(_ point: NSPoint) -> NSView? { nil }

		public override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			stop()
			guard window != nil else { return }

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

				let allowed = allows()
				pinch.began(allowsExpand: allowed.expand, allowsDismiss: allowed.dismiss, at: timestamp)
				return false
			}
			if phase.contains(.ended) || phase.contains(.cancelled) {
				let isCancelled = phase.contains(.cancelled) || !isEnabled
				if let outcome = pinch.ended(isCancelled: isCancelled, at: timestamp) { ended(outcome) }
				return false
			}
			guard isEnabled, pinch.changed(magnification: magnification, at: timestamp) else { return false }

			changed(pinch.scale)
			return true
		}
	}
}
