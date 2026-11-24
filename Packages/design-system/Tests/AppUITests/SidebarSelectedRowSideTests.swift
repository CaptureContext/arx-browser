import CoreGraphics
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
}
