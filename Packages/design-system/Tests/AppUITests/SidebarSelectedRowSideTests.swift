import SwiftUI
import Testing

@testable import AppUI

/// The button that scrolls back to the selected tab shows past the edge the tab lies beyond, and
/// not at all while the tab is on screen or isn't in the list.
@Suite
internal struct SidebarSelectedRowSideTests {
	private let visible: ClosedRange<CGFloat> = 100 ... 500

	@Test
	internal func aRowOnScreenNeedsNoButton() {
		let row = CGRect(x: 0, y: 200, width: 200, height: 36)
		#expect(SidebarSelectedRowSide.side(of: row, visible: visible) == .visible)
	}

	@Test
	internal func aRowScrolledPastAboveOrBelowShowsItsEdge() {
		#expect(SidebarSelectedRowSide.side(of: CGRect(x: 0, y: 20, width: 200, height: 36), visible: visible) == .above)
		#expect(SidebarSelectedRowSide.side(of: CGRect(x: 0, y: 900, width: 200, height: 36), visible: visible) == .below)
	}

	@Test
	internal func aRowHalfOnScreenCountsByItsMiddle() {
		// Its middle, 105, is just inside the top edge.
		#expect(SidebarSelectedRowSide.side(of: CGRect(x: 0, y: 87, width: 200, height: 36), visible: visible) == .visible)

		// Its middle, 95, is just past it.
		#expect(SidebarSelectedRowSide.side(of: CGRect(x: 0, y: 77, width: 200, height: 36), visible: visible) == .above)
	}

	@Test
	internal func aTabNotInTheListNeedsNoButton() {
		#expect(SidebarSelectedRowSide.side(of: nil, visible: visible) == .visible)
	}

	/// The values a hosted sidebar reported (DEV-1413): a 596 pt scroll view under a 128 pt
	/// header, at rest. Its `containerSize` was 468 and its offset -128, and the two together
	/// put the bottom edge at 340, a header's height short.
	@Test
	internal func theVisibleRowsRunFromTheHeaderToTheScrollViewsBottom() {
		let rows = SidebarSelectedRowSide.visibleRows(
			in: CGRect(x: 0, y: -128, width: 260, height: 596),
			insets: .init(top: 128, leading: 0, bottom: 0, trailing: 0)
		)
		#expect(rows == 0 ... 468)

		// The last row of a list that fits, 400 to 436, is in view.
		#expect(SidebarSelectedRowSide.side(of: CGRect(x: 8, y: 400, width: 244, height: 36), visible: rows) == .visible)
	}

	@Test
	internal func scrollingMovesTheVisibleRowsAndABottomInsetEndsThemEarlier() {
		let rows = SidebarSelectedRowSide.visibleRows(
			in: CGRect(x: 0, y: 342, width: 260, height: 596),
			insets: .init(top: 128, leading: 0, bottom: 40, trailing: 0)
		)
		#expect(rows == 470 ... 898)
	}

	@Test
	internal func insetsTallerThanTheScrollViewLeaveNoRowsRatherThanAReversedRange() {
		let rows = SidebarSelectedRowSide.visibleRows(
			in: CGRect(x: 0, y: -128, width: 260, height: 100),
			insets: .init(top: 128, leading: 0, bottom: 0, trailing: 0)
		)
		#expect(rows == 0 ... 0)
	}

	/// The button grows and fades in where it stands, and only fades with Reduce Motion.
	@Test
	internal func theButtonComesInInPlaceAndOnlyFadesWithReduceMotion() {
		#expect(SidebarSelectedRowButton.Entrance(reduceMotion: false) == .scaleAndFade)
		#expect(SidebarSelectedRowButton.Entrance(reduceMotion: true) == .fade)
	}
}
