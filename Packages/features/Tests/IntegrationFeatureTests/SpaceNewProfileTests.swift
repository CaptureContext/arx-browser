import AppUI
import BrowserCore
import BrowserEngineClient
import CustomDump
import Foundation
import MainFeature
import SidebarFeature
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1410: New Profile… in Create a Space's Profile pop-up and wherever a space's profile is
/// chosen. The profile made from the page becomes its choice and takes the page's space; the one
/// made for a move takes the space through the same question as a move to any other profile.
/// Cancelling the sheet creates and moves nothing.
@Suite(.dependencies)
@MainActor
internal struct SpaceNewProfileTests {
	// MARK: - Create a Space

	@Test
	internal func aProfileMadeFromCreateASpaceBecomesItsChoiceAndTakesTheSpace() async throws {
		let (store, organization) = makeStore()
		await store.send(.profileCreation(.ui(.present(.spaceCreation))))
		expectNoDifference(store.state.profileCreation, .init(purpose: .spaceCreation))
		await store.send(.profileCreation(.ui(.nameChanged(" Client "))))
		await store.send(.profileCreation(.ui(.create)))

		// The app saves it and the other windows get it, before any space uses it.
		await store.receive(\.synchronize)
		await store.receive(\.delegate.organizationChanged)
		await store.finish()

		// The profile alone: no space of its own, and the window stays where it was.
		var result = store.state.sidebar.organization
		try result.validate()
		let profile = try #require(result.profiles.last)
		expectNoDifference(profile.name, "Client")
		expectNoDifference(result.profiles.count, organization.profiles.count + 1)
		expectNoDifference(result.spaces, organization.spaces)
		expectNoDifference(store.state.sidebar.spaceID, organization.spaces[0].id)
		#expect(store.state.profileCreation == nil)
		expectNoDifference(store.state.spaceCreationProfile, profile.id)

		// Create Space, with the pop-up on the new profile.
		await store.send(.sidebar(.ui(.createSpace(name: "Project", profileID: profile.id, appearance: nil))))
		await store.finish()
		result = store.state.sidebar.organization
		try result.validate()
		let space = try #require(result.spaces.last)
		expectNoDifference(space.name, "Project")
		expectNoDifference(space.profileID, profile.id)
		expectNoDifference(store.state.sidebar.spaceID, space.id)
		#expect(store.state.spaceCreationProfile == nil)
	}

	@Test
	internal func cancellingFromCreateASpaceCreatesNothing() async throws {
		let (store, organization) = makeStore()
		await store.send(.profileCreation(.ui(.present(.spaceCreation))))
		await store.send(.profileCreation(.ui(.nameChanged("Client"))))
		await store.send(.profileCreation(.ui(.cancel)))
		await store.finish()
		#expect(store.state.profileCreation == nil)

		// Nothing for the pop-up to take: it keeps its earlier choice.
		#expect(store.state.spaceCreationProfile == nil)
		expectNoDifference(store.state.sidebar.organization, organization)

		// A Return that arrives for the closed sheet creates nothing either.
		await store.send(.profileCreation(.ui(.create)))
		await store.finish()
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	@Test
	internal func aBlankNameCreatesNothingAndKeepsTheSheet() async throws {
		let (store, organization) = makeStore()
		await store.send(.profileCreation(.ui(.present(.spaceCreation))))
		await store.send(.profileCreation(.ui(.nameChanged("  "))))
		await store.send(.profileCreation(.ui(.create)))
		await store.finish()
		expectNoDifference(store.state.profileCreation, .init(purpose: .spaceCreation, name: "  "))
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	// MARK: - Move Space to Profile

	@Test
	internal func aProfileMadeForAMoveAsksAndThenTakesTheSpace() async throws {
		let (store, organization) = makeStore()
		let work = organization.spaces[0]
		await store.send(.profileCreation(.ui(.present(.moveSpace(work.id)))))
		await store.send(.profileCreation(.ui(.nameChanged("Client"))))
		await store.send(.profileCreation(.ui(.create)))
		await store.receive(\.transfer.ui.moveSpaceToProfile)
		#expect(store.state.profileCreation == nil)

		// The same question a move to a profile that already existed asks.
		let profile = try #require(store.state.sidebar.organization.profiles.last)
		expectNoDifference(profile.name, "Client")
		expectNoDifference(store.state.sidebar.organization.spaces[id: work.id]?.profileID, work.profileID)
		expectNoDifference(
			store.state.pendingTabMove?.profileMoveConfirmation,
			.init(subject: .space("Work"), spaceName: "Work", profileName: "Client")
		)

		await store.send(.transfer(.ui(.confirmProfileMove)))
		await store.receive(\.transfer.event.movedAcrossProfiles)
		await store.skipReceivedActions(strict: false)
		await store.finish()

		let result = store.state.sidebar.organization
		try result.validate()
		let moved = try #require(result.spaces[id: work.id])
		expectNoDifference(moved.profileID, profile.id)
		expectNoDifference(moved.unpinnedTabs.count, work.unpinnedTabs.count)
		expectNoDifference(
			moved.unpinnedTabs.map { result.tabs[id: $0]?.profileID },
			moved.unpinnedTabs.map { _ in profile.id }
		)
		#expect(store.state.pendingTabMove == nil)

		// The pop-up of a Create a Space page isn't given a profile made for a move.
		#expect(store.state.spaceCreationProfile == nil)
	}

	/// A space with no tabs has nothing to reload, so it moves without the question, as it does
	/// to a profile that already existed.
	@Test
	internal func anEmptySpaceMovesToItsNewProfileAtOnce() async throws {
		let (store, organization) = makeStore()
		let personal = organization.spaces[1]
		await store.send(.profileCreation(.ui(.present(.moveSpace(personal.id)))))
		await store.send(.profileCreation(.ui(.nameChanged("Client"))))
		await store.send(.profileCreation(.ui(.create)))
		await store.skipReceivedActions(strict: false)
		await store.finish()

		let result = store.state.sidebar.organization
		try result.validate()
		let profile = try #require(result.profiles.last)
		expectNoDifference(profile.name, "Client")
		expectNoDifference(result.spaces[id: personal.id]?.profileID, profile.id)
		#expect(store.state.pendingTabMove == nil)
	}

	/// Cancel on the question leaves the space where it was. The profile was made and published
	/// before the question, so it stays, with no space yet.
	@Test
	internal func cancellingTheQuestionKeepsThePublishedProfile() async throws {
		let (store, organization) = makeStore()
		let work = organization.spaces[0]
		await store.send(.profileCreation(.ui(.present(.moveSpace(work.id)))))
		await store.send(.profileCreation(.ui(.nameChanged("Client"))))
		await store.send(.profileCreation(.ui(.create)))
		await store.receive(\.synchronize)
		await store.receive(\.delegate.organizationChanged)
		await store.skipReceivedActions(strict: false)
		#expect(store.state.pendingTabMove != nil)
		await store.send(.transfer(.ui(.cancelProfileMove)))
		await store.finish()

		let result = store.state.sidebar.organization
		try result.validate()
		expectNoDifference(result.profiles.last?.name, "Client")
		expectNoDifference(result.spaces, organization.spaces)
		#expect(store.state.pendingTabMove == nil)
	}

	@Test
	internal func cancellingFromMoveSpaceToProfileMovesNothing() async throws {
		let (store, organization) = makeStore()
		await store.send(.profileCreation(.ui(.present(.moveSpace(organization.spaces[0].id)))))
		await store.send(.profileCreation(.ui(.nameChanged("Client"))))
		await store.send(.profileCreation(.ui(.cancel)))
		await store.finish()
		#expect(store.state.profileCreation == nil)
		#expect(store.state.pendingTabMove == nil)
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	// MARK: - The Profiles menu and private windows

	/// The menu's New Profile still makes the profile with a first space and shows it.
	@Test
	internal func theProfilesMenuStillMakesAProfileWithItsSpace() async throws {
		let (store, organization) = makeStore()
		await store.send(.profileCreation(.ui(.present(.profile))))
		await store.send(.profileCreation(.ui(.nameChanged("Client"))))
		await store.send(.profileCreation(.ui(.create)))
		await store.receive(\.sidebar.ui.createProfile)
		await store.finish()

		let result = store.state.sidebar.organization
		try result.validate()
		let profile = try #require(result.profiles.last)
		let space = try #require(result.spaces.last)
		expectNoDifference(result.spaces.count, organization.spaces.count + 1)
		expectNoDifference(space.profileID, profile.id)
		expectNoDifference(space.name, "Client")
		expectNoDifference(store.state.sidebar.spaceID, space.id)
		#expect(store.state.spaceCreationProfile == nil)
	}

	@Test
	internal func aPrivateWindowOpensNoNewProfileSheet() async throws {
		let (store, organization) = makeStore(isPrivate: true)
		await store.send(.profileCreation(.ui(.present(.moveSpace(organization.spaces[0].id)))))
		await store.send(.profileCreation(.ui(.present(.spaceCreation))))
		await store.finish()
		#expect(store.state.profileCreation == nil)
		expectNoDifference(store.state.sidebar.organization, organization)
	}

	// MARK: - Fixture

	/// The window on Work, with its two tabs, and the empty Personal, both in the one profile.
	private func makeStore(isPrivate: Bool = false) -> (TestStoreOf<MainFeature>, BrowserOrganization) {
		let organization = IntegrationFeatureTests().fixture()
		var state = MainFeature.State(
			organization: organization,
			spaceID: organization.spaces[0].id,
			isPrivate: isPrivate
		)
		state.sidebar.select(organization.tabs[0].id)
		state.viewer.item.tab = organization.tabs[0]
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
