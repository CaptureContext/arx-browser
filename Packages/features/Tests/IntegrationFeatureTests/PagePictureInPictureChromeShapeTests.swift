import AppUI
import CoreGraphics
import SwiftUI
import Testing

@testable import AppFeature

/// DEV-1389: Page PiP's chrome opens out of the page card to the whole window, and closes back
/// onto it, rather than fading.
@Suite
internal struct PagePictureInPictureChromeShapeTests {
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
