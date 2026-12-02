import AppUI
import CoreGraphics
import SwiftUI
import Testing

@testable import AppFeature

/// DEV-1389: Page PiP's chrome opens out of the page card to the whole window, and closes back
/// onto it, rather than fading.
@Suite
internal struct PagePictureInPictureChromeShapeTests {
	private let window: CGRect = .init(x: 0, y: 0, width: 480, height: 345)

	@Test
	internal func closedItIsThePageCardAndOpenTheWindow() {
		let metrics = BrowserMetrics.LittleArx.self
		let closed = PagePictureInPictureChromeShape(progress: 0).path(in: window).boundingRect
		#expect(closed == .init(
			x: metrics.pageInset,
			y: metrics.toolbarHeight,
			width: window.width - 2 * metrics.pageInset,
			height: window.height - metrics.toolbarHeight - metrics.pageInset
		))

		let open = PagePictureInPictureChromeShape(progress: 1).path(in: window).boundingRect
		#expect(open == window)

		// Halfway, its top edge is halfway up the header.
		let half = PagePictureInPictureChromeShape(progress: 0.5).path(in: window).boundingRect
		#expect(half.minY == metrics.toolbarHeight / 2)
	}

	/// #7: with the header hidden at a top corner, the outline moves up with the page, keeping its
	/// size; with the header shown nothing has moved.
	@Test
	internal func closedAndLiftedItFollowsThePageUp() {
		let metrics = BrowserMetrics.LittleArx.self
		let lift = metrics.toolbarHeight - metrics.pageInset
		let closed = PagePictureInPictureChromeShape(progress: 0).path(in: window).boundingRect
		let lifted = PagePictureInPictureChromeShape(progress: 0, lift: lift).path(in: window).boundingRect
		#expect(lifted == closed.offsetBy(dx: 0, dy: -lift))

		// As far from the window's top edge as from its sides.
		#expect(lifted.minY == metrics.pageInset)
		#expect(lifted.minX == metrics.pageInset)
	}

	/// Little Arx's and Page PiP's corners are a titled window's, as the main window's are
	/// (DEV-1400), and the page's are concentric with them.
	@MainActor
	@Test
	internal func itsCornersAreTheMainWindows() {
		#expect(PagePictureInPicturePanel.cornerRadius == 16)
		#expect(BrowserMetrics.LittleArx.pageCornerRadius == 15)
	}

	/// The close button's centre is as far from the left edge as from the top (DEV-1400).
	@Test
	internal func theCloseButtonSitsOnTheCornersDiagonal() {
		let metrics = BrowserMetrics.LittleArx.self
		let centre = metrics.headerPadding + metrics.windowControlsInset + metrics.closeButtonWidth / 2
		#expect(centre == metrics.toolbarHeight / 2)
	}
}
