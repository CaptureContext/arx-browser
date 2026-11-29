import AppKit
import BrowserCore

/// Two-finger gestures over Page PiP's header (DEV-1342): a scroll moves the window in the
/// direction the fingers go, and a pinch resizes it around its centre. Over the page they stay
/// the page's. When the fingers lift the window settles at a corner, as after a drag: a flick
/// throws it on, with the velocity the scroll ended at; momentum events are ignored, since the
/// settle already glides. A mouse wheel, which has no precise deltas or phases, does nothing.
@MainActor
internal final class PagePictureInPictureGestures {
	private var samples: [PagePictureInPictureMotion.Sample] = []
	private var isScrolling: Bool = false
	private var pinchStart: CGSize?
	private var pinchScale: CGFloat = 1

	internal init() {}

	/// Handles `event` if it's a gesture over the header of `window`, moved by `mover`. Returns
	/// whether it did; otherwise the window handles the event as usual.
	internal func handle(
		_ event: NSEvent,
		in window: NSWindow,
		mover: PagePictureInPictureMover?,
		headerHeight: CGFloat
	) -> Bool {
		guard let mover else { return false }

		switch event.type {
		case .scrollWheel:
			// A gesture that began over the header keeps the window wherever the pointer goes.
			guard event.hasPreciseScrollingDeltas else { return false }
			if event.momentumPhase != [] { return isScrolling || isOnHeader(event, in: window, height: headerHeight) }
			if event.phase.contains(.began) {
				isScrolling = isOnHeader(event, in: window, height: headerHeight)
				samples = []
				if isScrolling { mover.stop() }
			}
			guard isScrolling else { return false }

			let offset = Self.scrollOffset(
				dx: event.scrollingDeltaX,
				dy: event.scrollingDeltaY,
				isInverted: event.isDirectionInvertedFromDevice
			)
			window.setFrameOrigin(.init(x: window.frame.minX + offset.dx, y: window.frame.minY + offset.dy))
			samples.append(.init(position: .init(x: window.frame.midX, y: window.frame.midY), time: event.timestamp))
			samples.removeAll { event.timestamp - $0.time > PagePictureInPictureMotion.velocityWindow * 2 }

			if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
				isScrolling = false
				mover.settle(velocity: PagePictureInPictureMotion.velocity(of: samples, at: event.timestamp))
			}
			return true

		case .magnify:
			if event.phase.contains(.began) {
				pinchStart = isOnHeader(event, in: window, height: headerHeight) ? window.frame.size : nil
				pinchScale = 1
				if pinchStart != nil { mover.stop() }
			}
			guard let start = pinchStart else { return false }

			pinchScale *= 1 + event.magnification
			let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
			let size = Self.pinchedSize(
				start,
				scale: pinchScale,
				minimum: window.minSize,
				maximum: PagePictureInPicturePanel.fitted(NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), in: visible)
			)
			let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
			window.setFrame(
				.init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
				display: true
			)
			if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
				pinchStart = nil
				mover.settle(velocity: .zero)
			}
			return true

		default:
			return false
		}
	}

	/// How far the window moves for a scroll's deltas, in screen coordinates (y up): the way the
	/// fingers went, whether or not the person scrolls naturally.
	internal static func scrollOffset(
		dx: CGFloat,
		dy: CGFloat,
		isInverted: Bool
	) -> CGVector {
		// Natural scrolling reports the fingers' own direction; the other setting reverses it.
		let sign: CGFloat = isInverted ? 1 : -1
		return .init(dx: dx * sign, dy: -dy * sign)
	}

	/// `start` scaled by `scale`, keeping its aspect ratio, and no smaller than `minimum` or larger
	/// than `maximum` in either side.
	internal static func pinchedSize(
		_ start: CGSize,
		scale: CGFloat,
		minimum: CGSize,
		maximum: CGSize
	) -> CGSize {
		guard start.width > 0, start.height > 0 else { return start }

		let lower = max(minimum.width / start.width, minimum.height / start.height)
		let upper = min(maximum.width / start.width, maximum.height / start.height)
		let clamped = min(max(scale, lower), max(lower, upper))
		return .init(width: (start.width * clamped).rounded(), height: (start.height * clamped).rounded())
	}

	private func isOnHeader(
		_ event: NSEvent,
		in window: NSWindow,
		height: CGFloat
	) -> Bool {
		guard let content = window.contentView else { return false }

		let point = content.convert(event.locationInWindow, from: nil)
		let fromTop = content.isFlipped ? point.y : content.bounds.height - point.y
		return fromTop >= 0 && fromTop <= height && content.bounds.contains(point)
	}
}
