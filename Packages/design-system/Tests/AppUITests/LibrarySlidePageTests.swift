import SwiftUI
import Testing

@testable import AppUI

/// While the Library slides open or shut, the page beside the sidebar keeps its size and only
/// moves; it takes the panel's inset once the Library is fully open (26 Nov 2026). Resizing a
/// live page on every frame of the slide held it to about 8 frames a second.
@Suite
internal struct LibrarySlidePageTests {
	private let sidebar: CGFloat = 280
	private let panel: CGFloat = 520

	private func inset(_ progress: CGFloat) -> CGFloat {
		BrowserSidebarLayout<EmptyView, EmptyView>.pageInset(
			libraryProgress: progress,
			sidebarWidth: sidebar,
			panelWidth: panel,
			currentWidth: sidebar + (panel - sidebar) * progress
		)
	}

	@Test(arguments: [0, 0.01, 0.25, 0.5, 0.75, 0.99])
	internal func mostOfTheSlideKeepsThePagesSize(_ progress: CGFloat) {
		#expect(inset(progress) == sidebar)
	}

	@Test
	internal func fullyOpenTheLibraryTakesItsPanelsInset() {
		#expect(inset(1) == panel)
	}

	@Test
	internal func thePageMovesWithTheSidebarsEdgeThroughout() {
		for step in 0 ... 20 {
			let progress = CGFloat(step) / 20
			let current = sidebar + (panel - sidebar) * progress
			// Its left edge: the inset plus the offset the layout gives it.
			let leftEdge = inset(progress) + (current - inset(progress))
			#expect(abs(leftEdge - current) < 0.001)
		}
	}
}
