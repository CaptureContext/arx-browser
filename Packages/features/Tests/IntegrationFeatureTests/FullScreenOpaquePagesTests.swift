import BrowserCore
import Foundation
import MainFeature
import Testing

@testable import AppFeature

/// DEV-1505 round 6 (Max, 15 Dec 2026): "disable transparent pages automatically in fullscreen
/// since there is no bg behind". A window in macOS full screen shows its pages opaque, and
/// transparent again once it leaves; a page in page full screen is opaque too.
@MainActor
internal struct FullScreenOpaquePagesTests {
	@Test
	internal func aWindowInFullScreenKeepsItsSpacesPagesOpaqueUntilItLeaves() {
		let state = fixture()
		let space = state.main.sidebar.spaceID
		let spaceTabs = Set(state.main.sidebar.organization.tabs(in: space).map(\.id))
		#expect(!spaceTabs.isEmpty)

		// On the desktop: nothing is kept opaque.
		#expect(state.pagesKeptOpaque(inFullScreen: []) == [])

		// In full screen: every tab of the space it shows, and the one its viewer shows.
		let inFullScreen = state.pagesKeptOpaque(inFullScreen: [state.main.id])
		#expect(inFullScreen.isSuperset(of: spaceTabs))
		#expect(inFullScreen.contains(state.workspace.tabs[0].id))

		// Other spaces' tabs aren't on its screen.
		let elsewhere = Set(state.main.sidebar.organization.tabs.map(\.id)).subtracting(spaceTabs)
			.subtracting([state.workspace.tabs[0].id])
		#expect(inFullScreen.isDisjoint(with: elsewhere))

		// Out again: transparent again.
		#expect(state.pagesKeptOpaque(inFullScreen: []) == [])
	}

	@Test
	internal func aWindowThatIsntOpenKeepsNothingOpaque() {
		let state = fixture()
		#expect(state.pagesKeptOpaque(inFullScreen: [UUID()]) == [])
	}

	@Test
	internal func aPageInPageFullScreenIsOpaque() {
		var state = fixture()
		let tab = state.workspace.tabs[0].id
		state.pageFullScreen = .init(tabID: tab, windowID: state.main.id)
		#expect(state.pagesKeptOpaque(inFullScreen: []) == [tab])
	}

	private func fixture() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(
			main: .init(
				organization: organization,
				spaceID: organization.spaces[0].id
			)
		)
		state.main.viewer.item.tab = organization.tabs[0]
		return state
	}
}
