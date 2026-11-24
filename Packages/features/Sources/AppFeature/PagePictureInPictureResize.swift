import AppKit

/// Resizing Page PiP from its top edge and top corners (DEV-1342). The header fills the top of the
/// window and moves it, so AppKit's own edge resize never got a press there: the top `band`
/// points of the header resize instead, with the resize cursor, and the rest of it still moves the
/// window. The decisions are plain values, tested on their own.
internal enum PagePictureInPictureResize: Equatable, Sendable {
	case top
	case topLeft
	case topRight

	/// How far down from the top edge a press resizes, and how far in from a side a press in
	/// that strip counts as the corner.
	internal static let band: CGFloat = 5
	internal static let corner: CGFloat = 14

	/// Which edge a press resizes, `fromTop` points below the window's top edge and `x` points from
	/// its left edge, in a window `width` wide. Nil below the band, where the header moves it.
	internal static func edge(
		fromTop: CGFloat,
		x: CGFloat,
		width: CGFloat
	) -> Self? {
		guard fromTop >= 0, fromTop < band, x >= 0, x <= width else { return nil }
		if x < corner { return .topLeft }
		if x > width - corner { return .topRight }
		return .top
	}

	/// The window's frame, in screen coordinates, after the mouse moved by `delta` from where the
	/// press began on this edge, `start` being the frame then. The bottom edge stays put, and the
	/// side a corner doesn't hold; the size never goes under `minimum`.
	internal func frame(
		from start: CGRect,
		by delta: CGVector,
		minimum: CGSize
	) -> CGRect {
		let height = max(minimum.height, start.height + delta.dy)
		var frame = CGRect(x: start.minX, y: start.minY, width: start.width, height: height)
		switch self {
		case .top:
			break

		case .topLeft:
			let width = max(minimum.width, start.width - delta.dx)
			frame.origin.x = start.maxX - width
			frame.size.width = width

		case .topRight:
			frame.size.width = max(minimum.width, start.width + delta.dx)
		}
		return frame
	}

	/// The resize cursor AppKit shows on the same edge of a window.
	@MainActor
	internal var cursor: NSCursor {
		switch self {
		case .top: .frameResize(position: .top, directions: .all)
		case .topLeft: .frameResize(position: .topLeft, directions: .all)
		case .topRight: .frameResize(position: .topRight, directions: .all)
		}
	}

	/// Resizes `window` from this edge with a press that began at `event`, following the mouse until
	/// the button is up.
	@MainActor
	internal func track(
		_ event: NSEvent,
		in window: NSWindow
	) {
		let start = window.frame
		let startMouse = NSEvent.mouseLocation
		while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
			let mouse = NSEvent.mouseLocation
			window.setFrame(
				frame(from: start, by: .init(dx: mouse.x - startMouse.x, dy: mouse.y - startMouse.y), minimum: window.minSize),
				display: true
			)
			if next.type == .leftMouseUp { return }
		}
	}
}
