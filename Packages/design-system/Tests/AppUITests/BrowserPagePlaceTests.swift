import Testing

@testable import AppUI

/// The page card's place while the page area moves between spaces (DEV-1433, DEV-1537).
@Suite
internal struct BrowserPagePlaceTests {
	/// A page alone keeps its place under the card coming in; a Split View pane leaves none, as its
	/// page travels with a ground of its own. At rest every card shows its ground.
	@Test
	internal func aSplitPaneLeavesNoPlaceWhileThePageAreaMoves() {
		#expect(BrowserPagePlace.isShown(isMoving: false, keepsPlace: true))
		#expect(BrowserPagePlace.isShown(isMoving: false, keepsPlace: false))
		#expect(BrowserPagePlace.isShown(isMoving: true, keepsPlace: true))
		#expect(!BrowserPagePlace.isShown(isMoving: true, keepsPlace: false))
	}
}
