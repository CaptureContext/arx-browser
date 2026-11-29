import AppKit
import CoreGraphics
import Testing

@testable import AppUI

/// A drag from a floating window's header controls moves the window, and its release never
/// triggers the control (DEV-1247).
@Suite
internal struct WindowControlDragTests {
	@Test
	internal func aClickWithoutMovementReachesTheControl() {
		var drag = WindowControlDrag()

		#expect(drag.mouseDown(at: .init(x: 100, y: 100), onHeader: true) == .deliver)
		#expect(drag.mouseDragged(to: .init(x: 102, y: 101)) == .deliver)
		#expect(drag.mouseUp() == .deliver)
		#expect(!drag.isTracking)
	}

	@Test
	internal func aDragPastTheThresholdMovesTheWindowFromWhereThePressStarted() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .init(x: 100, y: 100), onHeader: true)
		#expect(drag.mouseDragged(to: .init(x: 100 + WindowControlDrag.threshold, y: 100)) == .startDrag(from: .init(x: 100, y: 100)))
		// The rest of the drag and its release belong to the window.
		#expect(drag.mouseDragged(to: .init(x: 140, y: 120)) == .drop)
		#expect(drag.mouseUp() == .drop)
		#expect(!drag.isTracking)
	}

	/// DEV-1394: where the resize cursor shows, a press resizes; it never starts a header drag.
	@Test
	internal func pressesOnAResizeEdgeOrOutsideTheContentAreNotOnTheHeader() {
		func onHeader(fromTop: CGFloat, x: CGFloat, resizable: Bool = true) -> Bool {
			WindowControlDrag.isOnHeader(fromTop: fromTop, x: x, width: 400, headerHeight: 44, isResizable: resizable)
		}

		#expect(onHeader(fromTop: 20, x: 200))
		#expect(onHeader(fromTop: WindowControlDrag.resizeBand, x: WindowControlDrag.resizeBand))

		// The top edge and the sides of a resizable window.
		#expect(!onHeader(fromTop: 2, x: 200))
		#expect(!onHeader(fromTop: 20, x: 2))
		#expect(!onHeader(fromTop: 20, x: 398))

		// A borderless window's resize margin, outside its content.
		#expect(!onHeader(fromTop: 20, x: -3))
		#expect(!onHeader(fromTop: 20, x: 403))
		#expect(!onHeader(fromTop: -2, x: 200))

		// Below the header.
		#expect(!onHeader(fromTop: 60, x: 200))

		// A window that doesn't resize (the launcher bar) is header to its edges.
		#expect(onHeader(fromTop: 1, x: 1, resizable: false))
		#expect(!onHeader(fromTop: 20, x: -3, resizable: false))
	}

	@Test
	internal func theThresholdCountsDiagonalDistance() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .zero, onHeader: true)
		#expect(drag.mouseDragged(to: .init(x: 2, y: 2)) == .deliver)
		#expect(drag.mouseDragged(to: .init(x: 3, y: 3)) == .startDrag(from: .zero))
	}

	@Test
	internal func aPressOffTheHeaderIsLeftAlone() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .zero, onHeader: false)
		#expect(drag.mouseDragged(to: .init(x: 200, y: 0)) == .deliver)
		#expect(drag.mouseUp() == .deliver)
	}

	@Test
	internal func theNextPressAfterADragIsAClickAgain() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .zero, onHeader: true)
		_ = drag.mouseDragged(to: .init(x: 20, y: 0))

		// The window's move loop took the release, so none arrives here.
		#expect(drag.mouseDown(at: .init(x: 50, y: 50), onHeader: true) == .deliver)
		#expect(drag.mouseUp() == .deliver)
	}

	@Test
	internal func aNewPressForgetsAnUnfinishedOne() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .zero, onHeader: true)
		_ = drag.mouseDown(at: .init(x: 500, y: 500), onHeader: false)
		#expect(drag.mouseDragged(to: .init(x: 40, y: 0)) == .deliver)
		#expect(!drag.isTracking)
	}

	// MARK: - A field beside its text (DEV-1348)

	private static let held = WindowControlDrag.HeldPress(location: .init(x: 30, y: 12), clickCount: 1)

	@Test
	internal func aHeldPressReachesNothingWhileItMoves() {
		var drag = WindowControlDrag()

		#expect(drag.mouseDown(at: .zero, onHeader: true, holding: Self.held) == .hold)
		#expect(drag.mouseDragged(to: .init(x: 2, y: 1)) == .hold)
		#expect(drag.isTracking)
	}

	@Test
	internal func aHeldPressThatMovesDragsTheWindowAndTheFieldNeverSeesIt() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .init(x: 10, y: 10), onHeader: true, holding: Self.held)
		#expect(drag.mouseDragged(to: .init(x: 30, y: 10)) == .startDrag(from: .init(x: 10, y: 10)))
		#expect(drag.mouseUp() == .drop)
		#expect(!drag.isTracking)
	}

	@Test
	internal func aHeldClickHandsTheFieldItsPressThenTheRelease() {
		var drag = WindowControlDrag()

		_ = drag.mouseDown(at: .zero, onHeader: true, holding: Self.held)
		_ = drag.mouseDragged(to: .init(x: 1, y: 1))
		#expect(drag.mouseUp() == .releaseHeld(Self.held))
		#expect(!drag.isTracking)
	}

	@Test
	internal func aPressOffTheHeaderIsNeverHeld() {
		var drag = WindowControlDrag()

		#expect(drag.mouseDown(at: .zero, onHeader: false, holding: Self.held) == .deliver)
		#expect(drag.mouseUp() == .deliver)
	}

	@Test
	@MainActor
	internal func onlyTheTypedTextIsText() {
		let field = NSTextField(frame: .init(x: 0, y: 0, width: 400, height: 30))
		field.font = .systemFont(ofSize: 15)
		let window = NSWindow(contentRect: field.frame, styleMask: [.borderless], backing: .buffered, defer: true)
		window.contentView?.addSubview(field)
		let title = field.cell?.titleRect(forBounds: field.bounds) ?? field.bounds

		#expect(!WindowControlDrag.isOnText(field, at: .init(x: title.minX + 2, y: 15)), "An empty field has no text")

		field.stringValue = "arxbrowser"
		let width = field.attributedStringValue.size().width
		#expect(WindowControlDrag.isOnText(field, at: .init(x: title.minX + width / 2, y: 15)))
		#expect(!WindowControlDrag.isOnText(field, at: .init(x: title.minX + width + 40, y: 15)))
		#expect(!WindowControlDrag.isOnText(field, at: .init(x: 390, y: 15)))
	}
}
