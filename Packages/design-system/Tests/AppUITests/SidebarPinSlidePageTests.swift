import SwiftUI
import Testing

@testable import AppUI

/// While the sidebar pins or unpins, the page keeps one size for the whole slide and only moves;
/// it takes its new width once, at rest (28 Nov 2026). Resizing a live page on every frame of
/// the slide sends it through a layout each frame.
@Suite
internal struct SidebarPinSlidePageTests {
	private typealias Layout = BrowserSidebarLayout<EmptyView, EmptyView>

	private let sidebar: CGFloat = 280
	private let window: CGFloat = 1200

	private func placement(
		docked: CGFloat,
		isSizedForDock: Bool
	) -> SidebarPagePlacement {
		// `docked` stands for the slide's interpolated position, 0 hidden and 1 docked.
		let placement = Layout.pagePlacement(
			isDocked: true,
			isSizedForDock: isSizedForDock,
			libraryProgress: 0,
			sidebarWidth: sidebar,
			panelWidth: 520,
			currentWidth: sidebar
		)
		return .init(narrowing: placement.narrowing, offset: placement.offset * docked)
	}

	private func pageWidth(_ placement: SidebarPagePlacement) -> CGFloat {
		window - placement.narrowing
	}

	@Test
	internal func unpinningGrowsThePageAtOnce() {
		#expect(Layout.isPageSizedForDock(whenPinnedChangesTo: false, animated: true) == false)
	}

	@Test
	internal func pinningNarrowsThePageOnlyWhenTheSlideEnds() {
		#expect(Layout.isPageSizedForDock(whenPinnedChangesTo: true, animated: true) == nil)
	}

	@Test(arguments: [true, false])
	internal func withoutMotionThePageSwitchesAtOnce(_ isPinned: Bool) {
		#expect(Layout.isPageSizedForDock(whenPinnedChangesTo: isPinned, animated: false) == isPinned)
	}

	@Test
	internal func atRestThePageFillsTheRoomBesideTheSidebar() {
		let docked = Layout.pagePlacement(
			isDocked: true,
			isSizedForDock: true,
			libraryProgress: 0,
			sidebarWidth: sidebar,
			panelWidth: 520,
			currentWidth: sidebar
		)
		#expect(docked == .init(narrowing: sidebar, offset: sidebar))

		let hidden = Layout.pagePlacement(
			isDocked: false,
			isSizedForDock: false,
			libraryProgress: 0,
			sidebarWidth: sidebar,
			panelWidth: 520,
			currentWidth: sidebar
		)
		#expect(hidden == .init(narrowing: 0, offset: 0))
	}

	@Test
	internal func throughoutASlideThePageKeepsOneWidthAndReachesTheWindowsFarEdge() {
		// Pinning slides at the full width; unpinning has already grown to it. A reversal
		// mid-slide keeps whichever width the page had, so either way the slide is at one size.
		for step in 0 ... 20 {
			let docked = CGFloat(step) / 20
			let sliding = placement(docked: docked, isSizedForDock: false)
			#expect(pageWidth(sliding) == window)
			#expect(sliding.offset + pageWidth(sliding) >= window)
			#expect(abs(sliding.offset - sidebar * docked) < 0.001)
		}
	}

	@Test
	internal func narrowingAtRestDoesntMoveThePage() {
		let before = placement(docked: 1, isSizedForDock: false)
		let after = placement(docked: 1, isSizedForDock: true)
		#expect(before.offset == after.offset)
		#expect(after.offset + pageWidth(after) == window)
	}

	@Test
	internal func theLibrarySlideStillKeepsThePagesSize() {
		for step in 0 ..< 20 {
			let progress = CGFloat(step) / 20
			let current = sidebar + (520 - sidebar) * progress
			let placement = Layout.pagePlacement(
				isDocked: true,
				isSizedForDock: true,
				libraryProgress: progress,
				sidebarWidth: sidebar,
				panelWidth: 520,
				currentWidth: current
			)
			#expect(placement.narrowing == sidebar)
			#expect(abs(placement.offset - current) < 0.001)
		}
	}
}
