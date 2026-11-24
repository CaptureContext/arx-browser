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
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 4, x: 200, width: 480), .top)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 2, x: 3, width: 480), .topLeft)
		expectNoDifference(PagePictureInPictureResize.edge(fromTop: 2, x: 476, width: 480), .topRight)

		// The header under the strip moves the window, and a press outside it is nothing of this.
		#expect(PagePictureInPictureResize.edge(fromTop: 5, x: 200, width: 480) == nil)
		#expect(PagePictureInPictureResize.edge(fromTop: 22, x: 200, width: 480) == nil)
		#expect(PagePictureInPictureResize.edge(fromTop: -1, x: 200, width: 480) == nil)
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
