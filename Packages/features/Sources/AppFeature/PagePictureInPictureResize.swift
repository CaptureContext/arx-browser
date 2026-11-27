import AppKit
import AppUI

/// Resizing Page PiP from its header's edges: the top edge and top corners (DEV-1342), and the
/// sides beside the header (DEV-1394). The header fills the top of the window and moves it, so
/// AppKit's own edge resize never got a press there: the outer `band` points of the header resize
/// instead, with the resize cursor, and the rest of it still moves the window. The decisions are
/// plain values, tested on their own.
internal enum PagePictureInPictureResize: Equatable, Sendable {
	case top
	case topLeft
	case topRight
	case left
	case right

	/// How far down from the top edge, and in from a side, a press resizes: the header's own
	/// padding around its controls, so only a press among them moves the window and the resize
	/// cursor's edge never does (DEV-1394). And how far in from a side a press in the top strip
	/// counts as the corner.
	internal static let band: CGFloat = (BrowserMetrics.LittleArx.toolbarHeight - BrowserMetrics.LittleArx.addressHeight) / 2
	internal static let sideBand: CGFloat = 8
	internal static let corner: CGFloat = 14

	/// Which edge a press on the header resizes, `fromTop` points below the window's top edge and
	/// `x` points from its left edge, in a window `width` wide. Nil inside the bands, where the
	/// header moves it.
	internal static func edge(
		fromTop: CGFloat,
		x: CGFloat,
		width: CGFloat
	) -> Self? {
		guard fromTop >= 0, x >= 0, x <= width else { return nil }
		if fromTop < band {
			if x < corner { return .topLeft }
			if x > width - corner { return .topRight }
			return .top
		}
		if x < sideBand { return .left }
		if x > width - sideBand { return .right }
		return nil
	}

	/// Where a view in the header shows each edge's resize cursor, in its own coordinates: the
	/// header's bands, `headerHeight` tall, in a window `windowWidth` by `windowHeight`, clipped to
	/// the view's `bounds`. `convert` takes a rect from the window's coordinates to the view's.
	///
	/// A band the view doesn't reach is left out. The view sits among the header's controls, away
	/// from the sides, and AppKit throws for the null rect a missed intersection gives, which
	/// crashed Arx the first time the pointer entered the window.
	internal static func cursorRects(
		windowWidth width: CGFloat,
		windowHeight: CGFloat,
		headerHeight: CGFloat,
		in bounds: CGRect,
		convert: (CGRect) -> CGRect
	) -> [(CGRect, Self)] {
		let sideHeight = max(headerHeight - band, 0)
		let bands: [(CGRect, Self)] = [
			(.init(x: 0, y: 0, width: corner, height: band), .topLeft),
			(.init(x: corner, y: 0, width: max(width - corner * 2, 0), height: band), .top),
			(.init(x: width - corner, y: 0, width: corner, height: band), .topRight),
			(.init(x: 0, y: band, width: sideBand, height: sideHeight), .left),
			(.init(x: width - sideBand, y: band, width: sideBand, height: sideHeight), .right),
		]
		return bands.compactMap { rect, edge in
			// Measured from the window's top edge; the window's coordinates start at its bottom.
			let windowRect = CGRect(x: rect.minX, y: windowHeight - rect.maxY, width: rect.width, height: rect.height)
			let visible = convert(windowRect).intersection(bounds)
			guard !visible.isNull, !visible.isEmpty else { return nil }

			return (visible, edge)
		}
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

		case .left:
			let width = max(minimum.width, start.width - delta.dx)
			return .init(x: start.maxX - width, y: start.minY, width: width, height: start.height)

		case .right:
			return .init(x: start.minX, y: start.minY, width: max(minimum.width, start.width + delta.dx), height: start.height)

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
		case .left: .frameResize(position: .left, directions: .all)
		case .right: .frameResize(position: .right, directions: .all)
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
