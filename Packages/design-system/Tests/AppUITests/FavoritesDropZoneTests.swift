@testable import AppUI
import Testing

/// Hiding the empty Favorites card hides only its hint (DEV-1481): with no favorites, a drag that
/// Favorites can take still shows the card to drop on.
internal struct FavoritesDropZoneTests {
	@Test(arguments: [false, true])
	internal func theCardShowsAtRestUntilItIsHidden(_ isDismissed: Bool) {
		let shows = FavoritesGrid.showsDropZone(
			isDismissed: isDismissed,
			isDragging: false,
			dragRefusesZone: false,
			holdsCell: false,
			isEmpty: true
		)
		#expect(shows == !isDismissed)
	}

	@Test(arguments: [false, true])
	internal func aDragShowsTheCardWhetherOrNotItWasHidden(_ isDismissed: Bool) {
		#expect(FavoritesGrid.showsDropZone(
			isDismissed: isDismissed,
			isDragging: true,
			dragRefusesZone: false,
			holdsCell: false,
			isEmpty: true
		))
	}

	@Test
	internal func aFoldersDragLeavesAHiddenCardHidden() {
		#expect(!FavoritesGrid.showsDropZone(
			isDismissed: true,
			isDragging: true,
			dragRefusesZone: true,
			holdsCell: false,
			isEmpty: true
		))

		// A card still showing stays, refusing the folder, so the rows don't move (DEV-1230).
		#expect(FavoritesGrid.showsDropZone(
			isDismissed: false,
			isDragging: true,
			dragRefusesZone: true,
			holdsCell: false,
			isEmpty: true
		))
	}

	@Test(arguments: [false, true])
	internal func favoritesOrAHeldCellShowTheGridInstead(_ isDismissed: Bool) {
		#expect(!FavoritesGrid.showsDropZone(
			isDismissed: isDismissed,
			isDragging: true,
			dragRefusesZone: false,
			holdsCell: false,
			isEmpty: false
		))
		#expect(!FavoritesGrid.showsDropZone(
			isDismissed: isDismissed,
			isDragging: true,
			dragRefusesZone: false,
			holdsCell: true,
			isEmpty: true
		))
	}
}
