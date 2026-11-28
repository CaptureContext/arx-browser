import SwiftUI
import Testing

@testable import AppUI

/// The page card's margin beside the docked sidebar is padding only at rest; during the pin or
/// unpin slide it moves and clips the page, so the page keeps one size (28 Nov 2026).
@Suite
internal struct BrowserPageCardInsetTests {
	private let inset: CGFloat = BrowserMetrics.PageCard.inset

	private func layers(
		isDocked: Bool,
		isSizedForDock: Bool?
	) -> BrowserPageCardInsetLayers {
		.layers(isDocked: isDocked, isSizedForDock: isSizedForDock, inset: inset)
	}

	@Test(arguments: [true, false])
	internal func thePaddingChangesOnlyWithTheRestingSize(_ isSizedForDock: Bool) {
		let docked = layers(isDocked: true, isSizedForDock: isSizedForDock)
		let hidden = layers(isDocked: false, isSizedForDock: isSizedForDock)
		#expect(docked.padding == hidden.padding)
	}

	@Test
	internal func dockedAtRestItIsAPlainPadding() {
		let docked = layers(isDocked: true, isSizedForDock: true)
		#expect(docked == .init(padding: inset, visibleInset: inset, isClippedToVisibleInset: false))
	}

	@Test
	internal func edgeToEdgeAtRestItClipsNothing() {
		let hidden = layers(isDocked: false, isSizedForDock: false)
		#expect(hidden.padding == 0)
		#expect(hidden.visibleInset == 0)
		#expect(hidden.visibleCornerRadius == 0)
	}

	@Test
	internal func pinningTheMarginSlidesInOverAFullSizePage() {
		let pinning = layers(isDocked: true, isSizedForDock: false)
		#expect(pinning.padding == 0)
		#expect(pinning.visibleInset == inset)
		#expect(pinning.isClippedToVisibleInset)
		#expect(pinning.visibleCornerRadius == BrowserMetrics.PageCard.cornerRadius)
	}

	@Test
	internal func outsideASidebarLayoutTheMarginFollowsThePin() {
		#expect(layers(isDocked: true, isSizedForDock: nil).padding == inset)
		#expect(layers(isDocked: false, isSizedForDock: nil).padding == 0)
		#expect(!layers(isDocked: true, isSizedForDock: nil).isClippedToVisibleInset)
	}
}
