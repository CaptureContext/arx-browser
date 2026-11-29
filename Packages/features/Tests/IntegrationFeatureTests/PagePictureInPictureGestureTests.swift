import CoreGraphics
import CustomDump
import Testing

@testable import AppFeature

/// DEV-1342: two fingers over Page PiP's header move it the way they go and pinch it larger or
/// smaller, keeping its shape and its limits.
@Suite
@MainActor
internal struct PagePictureInPictureGestureTests {
	@Test
	internal func theWindowFollowsTheFingersEitherScrollSetting() {
		// Natural scrolling: the deltas are the fingers' own; up the screen is down in AppKit's deltas.
		expectNoDifference(
			PagePictureInPictureGestures.scrollOffset(dx: 10, dy: 5, isInverted: true),
			.init(dx: 10, dy: -5)
		)

		// The other setting reverses the deltas, and the window still follows the fingers.
		expectNoDifference(
			PagePictureInPictureGestures.scrollOffset(dx: -10, dy: -5, isInverted: false),
			.init(dx: 10, dy: -5)
		)
	}

	@Test
	internal func aPinchKeepsTheShapeWithinTheLimits() {
		let start = CGSize(width: 480, height: 300)
		let minimum = CGSize(width: 300, height: 201)
		let maximum = CGSize(width: 1200, height: 900)

		expectNoDifference(
			PagePictureInPictureGestures.pinchedSize(start, scale: 1.5, minimum: minimum, maximum: maximum),
			.init(width: 720, height: 450)
		)

		// Smaller stops once either side reaches the minimum, the shape kept.
		expectNoDifference(
			PagePictureInPictureGestures.pinchedSize(start, scale: 0.1, minimum: minimum, maximum: maximum),
			.init(width: 322, height: 201)
		)

		// Larger stops once either side reaches the maximum.
		expectNoDifference(
			PagePictureInPictureGestures.pinchedSize(start, scale: 10, minimum: minimum, maximum: maximum),
			.init(width: 1200, height: 750)
		)
	}
}
