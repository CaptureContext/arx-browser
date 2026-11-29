import CoreGraphics
import CustomDump
import Testing

@testable import AppFeature

/// DEV-1342: Page PiP resizes from its top edge and top corners, which its header used to take
/// for a move; a press below that strip still moves the window.
@Suite
internal struct PagePictureInPictureResizeTests {
	@Test
	internal func theTopStripResizesAndTheHeaderBelowItMoves() {
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 0, x: 200, width: 480), .top)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 6, x: 200, width: 480), .top)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 2, x: 3, width: 480), .topLeft)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 2, x: 476, width: 480), .topRight)

		// The header under the strip moves the window, and a press outside it is nothing of this.
		#expect(PagePictureInPictureResize.edge(fromTop: 7, x: 200, width: 480) == nil)
		#expect(PagePictureInPictureResize.edge(fromTop: 22, x: 200, width: 480) == nil)
		#expect(PagePictureInPictureResize.edge(fromTop: -1, x: 200, width: 480) == nil)
	}

	/// DEV-1394: the header's padding around its controls resizes, so the resize cursor's edge never
	/// moves the window; only a press among the controls does.
	@Test
	internal func theHeadersPaddingResizes() {
		#expect(PagePictureInPictureResize.band == 7)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 20, x: 2, width: 480), .left)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 20, x: 7, width: 480), .left)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 20, x: 473, width: 480), .right)
		#expect(PagePictureInPictureResize.edge(fromTop: 20, x: 8, width: 480) == nil)
		#expect(PagePictureInPictureResize.edge(fromTop: 20, x: 472, width: 480) == nil)

		let start = CGRect(x: 100, y: 100, width: 480, height: 345)
		let minimum = CGSize(width: 300, height: 201)

		// A side changes only the width, from the edge it holds; the height stays.
		expectNoDifference(
			PagePictureInPictureResize.left.frame(from: start, by: .init(dx: -30, dy: 50), minimum: minimum),
			.init(x: 70, y: 100, width: 510, height: 345)
		)
		expectNoDifference(
			PagePictureInPictureResize.right.frame(from: start, by: .init(dx: -400, dy: 0), minimum: minimum),
			.init(x: 100, y: 100, width: 300, height: 345)
		)
	}

	/// A drag view among the header's controls reaches neither side, so only the top bands it
	/// overlaps get a cursor, and no rect is null: AppKit throws for one, which crashed Arx as the
	/// pointer entered Page PiP.
	@Test
	internal func cursorRectsSkipTheBandsAViewDoesntReach() {
		// A 480 × 345 window; the view is 300 × 30 at x 90, from the window's top edge down.
		let view = CGRect(x: 90, y: 345 - 30, width: 300, height: 30)
		let rects = PagePictureInPictureResize.cursorRects(
			windowWidth: 480,
			windowHeight: 345,
			headerHeight: 30,
			in: .init(origin: .zero, size: view.size),
			convert: { $0.offsetBy(dx: -view.minX, dy: -view.minY) }
		)

		expectNoDifference(rects.map(\.1), [.top])
		expectNoDifference(rects.map(\.0), [.init(x: 0, y: 30 - 7, width: 300, height: 7)])

		// A view over the whole header gets every band.
		let header = PagePictureInPictureResize.cursorRects(
			windowWidth: 480,
			windowHeight: 345,
			headerHeight: 30,
			in: .init(x: 0, y: 0, width: 480, height: 30),
			convert: { $0.offsetBy(dx: 0, dy: -(345 - 30)) }
		)
		expectNoDifference(header.map(\.1), [.topLeft, .top, .topRight, .left, .right])
		#expect(header.allSatisfy { !$0.0.isNull && !$0.0.isEmpty })
	}

	@Test
	internal func theTopEdgeGrowsUpAndTheBottomStays() {
		let start = CGRect(x: 100, y: 100, width: 480, height: 345)
		let minimum = CGSize(width: 300, height: 201)

		expectNoDifference(
			PagePictureInPictureResize.top.frame(from: start, by: .init(dx: 40, dy: 30), minimum: minimum),
			.init(x: 100, y: 100, width: 480, height: 375)
		)
		expectNoDifference(
			PagePictureInPictureResize.topLeft.frame(from: start, by: .init(dx: -20, dy: 10), minimum: minimum),
			.init(x: 80, y: 100, width: 500, height: 355)
		)
		expectNoDifference(
			PagePictureInPictureResize.topRight.frame(from: start, by: .init(dx: 20, dy: 0), minimum: minimum),
			.init(x: 100, y: 100, width: 500, height: 345)
		)
	}

	@Test
	internal func itNeverGoesUnderTheMinimum() {
		let start = CGRect(x: 100, y: 100, width: 480, height: 345)
		let minimum = CGSize(width: 300, height: 201)

		// The left side stops where the minimum width puts it; the right side stays.
		expectNoDifference(
			PagePictureInPictureResize.topLeft.frame(from: start, by: .init(dx: 400, dy: -400), minimum: minimum),
			.init(x: 280, y: 100, width: 300, height: 201)
		)
	}
}
