import AppUI
import BrowserCore
import BrowserEngineClient
import CustomDump
import Foundation
@testable import MainFeature
import SidebarFeature
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1423: the Create a Space page. Its theme shows on the window's chrome while the page
/// shows, goes with Cancel or with leaving the page, and stays as the new space's on Create
/// Space. New Space, wherever it's asked from, opens the page and creates nothing until then.
@Suite(.dependencies)
@MainActor
internal struct SpaceCreationPageTests {
	private static let theme: AppearanceOverride = .init(theme: .dark, tintHue: 200, tintIntensity: 0.7)

	// MARK: - Theme preview

	@Test
	internal func theChosenThemeShowsOnTheChromeWhileThePageShows() async throws {
		let (store, organization) = makeStore()
		let profile = try #require(organization.profiles.first)
		let resting: AppearanceOverride = store.state.chromeAppearance()
		expectNoDifference(resting, organization.appearance(ofSpace: organization.spaces[0].id))

		// The page opened: nothing chosen yet, so the chrome is the shown space's.
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: nil))))
		expectNoDifference(store.state.spaceCreationDraft, .init(profileID: profile.id))
		expectNoDifference(store.state.chromeAppearance(), resting)

		// A drag in the theme panel, before anything is chosen.
		let dragged: AppearanceOverride = .init(tintHue: 40, tintIntensity: 0.3)
		expectNoDifference(store.state.chromeAppearance(draftPreview: dragged), dragged.over(profile.appearance))

		// The choice, over the draft's profile.
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: Self.theme))))
		expectNoDifference(store.state.chromeAppearance(), Self.theme.over(profile.appearance))
		#expect(store.state.chromeAppearance() != resting)

		// A further drag stands in for the choice, and its end shows the choice again.
		expectNoDifference(store.state.chromeAppearance(draftPreview: dragged), dragged.over(profile.appearance))
		expectNoDifference(store.state.chromeAppearance(), Self.theme.over(profile.appearance))

		// Nothing is saved for it.
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	@Test
	internal func theThemeIsOverTheDraftsProfile() async throws {
		var organization = IntegrationFeatureTests().fixture()
		let tinted: AppearanceOverride = .init(tintHue: 300, grainEnabled: true)
		organization.profiles.append(.init(id: .init(rawValue: UUID(70)), name: "Client", appearance: tinted))
		let (store, _) = makeStore(organization: organization)
		let client = try #require(store.state.sidebar.organization.profiles.last)

		let theme: AppearanceOverride = .init(theme: .light)
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: client.id, appearance: theme))))
		expectNoDifference(store.state.chromeAppearance(), .init(theme: .light, tintHue: 300, grainEnabled: true))
	}

	@Test
	internal func cancelAndLeavingReturnTheChromeToTheSpaces() async throws {
		let (store, organization) = makeStore()
		let profile = try #require(organization.profiles.first)
		let resting: AppearanceOverride = store.state.chromeAppearance()
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: Self.theme))))
		#expect(store.state.chromeAppearance() != resting)

		// Cancel and Esc drop the page's theme as it starts to leave.
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: nil))))
		expectNoDifference(store.state.chromeAppearance(), resting)

		// A swipe back or a space chosen elsewhere leaves with the theme still chosen.
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: Self.theme))))
		#expect(store.state.chromeAppearance() != resting)

		// The page is taken down once the sidebar rests on a space, however it was left.
		await store.send(.spaceCreation(.ui(.dismissed)))
		#expect(store.state.spaceCreationDraft == nil)
		expectNoDifference(store.state.chromeAppearance(), resting)

		// A drag that ends after the page has gone shows nothing.
		expectNoDifference(store.state.chromeAppearance(draftPreview: Self.theme), resting)

		// The page reports its leaving once more as it's taken down.
		await store.send(.spaceCreation(.ui(.dismissed)))
		await store.finish()
		expectNoDifference(store.state.chromeAppearance(), resting)
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	@Test
	internal func createSpaceKeepsTheThemeAsTheNewSpaces() async throws {
		let (store, organization) = makeStore()
		let profile = try #require(organization.profiles.first)
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: Self.theme))))
		let previewed: AppearanceOverride = store.state.chromeAppearance()

		await store.send(.sidebar(.ui(.createSpace(name: "Project", profileID: profile.id, appearance: Self.theme))))
		await store.finish()
		let result = store.state.sidebar.organization
		try result.validate()
		let space = try #require(result.spaces.last)
		expectNoDifference(result.spaces.count, organization.spaces.count + 1)
		expectNoDifference(space.appearance, Self.theme)
		expectNoDifference(store.state.sidebar.spaceID, space.id)

		// The draft is done with, and the chrome looks as it did while choosing.
		#expect(store.state.spaceCreationDraft == nil)
		expectNoDifference(store.state.chromeAppearance(), previewed)
	}

	@Test
	internal func aPrivateWindowKeepsItsOwnLook() async throws {
		let (store, organization) = makeStore(isPrivate: true)
		let profile = try #require(organization.profiles.first)
		let resting: AppearanceOverride = store.state.chromeAppearance()
		await store.send(.spaceCreation(.ui(.draftChanged(profileID: profile.id, appearance: Self.theme))))
		#expect(store.state.spaceCreationDraft == nil)
		expectNoDifference(store.state.chromeAppearance(), resting)
	}

	// MARK: - New Space

	@Test
	internal func newSpaceOpensThePageAndCreatesNothingUntilCreateSpace() async throws {
		let (store, organization) = makeStore { state in
			state.sidebar.sidebarIsVisible = false
			state.isLibraryOpen = true
		}
		let profile = try #require(organization.profiles.first)

		// The footer's +, the Library's menu, the menu bar, the shortcut and the command bar.
		await store.send(.spaceCreation(.ui(.present)))
		await store.finish()
		expectNoDifference(store.state.spaceCreationRequests, 1)
		expectNoDifference(store.state.sidebar.organization, organization)
		expectNoDifference(store.state.sidebar.spaceID, organization.spaces[0].id)

		// The page is in the sidebar, which shows for it.
		#expect(store.state.sidebar.sidebarIsVisible)

		// Asked again, the sidebar is asked again, and still nothing is made.
		await store.send(.spaceCreation(.ui(.present)))
		await store.finish()
		expectNoDifference(store.state.spaceCreationRequests, 2)
		expectNoDifference(store.state.sidebar.organization, organization)

		// Create Space on the page.
		await store.send(.sidebar(.ui(.createSpace(name: "Project", profileID: profile.id, appearance: nil))))
		await store.finish()
		let result = store.state.sidebar.organization
		expectNoDifference(result.spaces.count, organization.spaces.count + 1)
		expectNoDifference(result.spaces.last?.name, "Project")
		expectNoDifference(store.state.sidebar.spaceID, result.spaces.last?.id)
		#expect(!store.state.isLibraryOpen)
	}

	@Test
	internal func theNewSpaceCommandOpensThePage() async throws {
		let (store, organization) = makeStore()
		let action = try #require(store.state.organizationAction(for: .newSpace))
		await store.send(action)
		await store.finish()
		expectNoDifference(store.state.spaceCreationRequests, 1)
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	/// With `ARX_SWIPE_TO_CREATE_SPACE` off there's no page, and New Space makes a space at once,
	/// as it did before the page.
	@Test
	internal func withoutThePageNewSpaceMakesASpaceAtOnce() async throws {
		let (store, organization) = makeStore(offersSpaceCreationPage: false) { $0.isLibraryOpen = true }
		await store.send(.spaceCreation(.ui(.present)))
		await store.receive(\.sidebar.ui.newSpace)
		await store.finish()
		expectNoDifference(store.state.spaceCreationRequests, 0)
		let result = store.state.sidebar.organization
		expectNoDifference(result.spaces.count, organization.spaces.count + 1)
		expectNoDifference(store.state.sidebar.spaceID, result.spaces.last?.id)
		#expect(!store.state.isLibraryOpen)
	}

	/// A private window has no page: its New Space is as before.
	@Test
	internal func aPrivateWindowsNewSpaceMakesASpaceAtOnce() async throws {
		let (store, organization) = makeStore(isPrivate: true)
		await store.send(.spaceCreation(.ui(.present)))
		await store.receive(\.sidebar.ui.newSpace)
		await store.finish()
		expectNoDifference(store.state.spaceCreationRequests, 0)
		expectNoDifference(store.state.sidebar.organization.spaces.count, organization.spaces.count + 1)
	}

	// MARK: - Fixture

	private func makeStore(
		organization: BrowserOrganization = IntegrationFeatureTests().fixture(),
		isPrivate: Bool = false,
		offersSpaceCreationPage: Bool = true,
		_ prepare: (inout MainFeature.State) -> Void = { _ in }
	) -> (TestStoreOf<MainFeature>, BrowserOrganization) {
		var state = MainFeature.State(
			organization: organization,
			spaceID: organization.spaces[0].id,
			isPrivate: isPrivate,
			offersSpaceCreationPage: offersSpaceCreationPage
		)
		state.sidebar.select(organization.tabs[0].id)
		state.viewer.item.tab = organization.tabs[0]
		prepare(&state)
		let snapshots = organization

		// Clear of the fixture's own IDs, which count up from 0.
		let next = LockIsolated(100)
		let store = TestStore(initialState: state) { MainFeature() } withDependencies: {
			$0.uuid = .init {
				next.withValue { value in
					defer { value += 1 }
					return UUID(value)
				}
			}
			$0.browserEngine.snapshot = { id in
				snapshots.tabs[id: id].map { .init(navigation: .init(url: $0.restoration.url), revision: 1) }
			}
			$0.browserEngine.prepareProfile = { _ in }
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserEngine.permitsClosing = { _ in true }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		return (store, store.state.sidebar.organization)
	}
}
