import BrowserCore
import BrowserEngineClient
import CommandBarFeature
import Foundation
import MainFeature
import Testing
import _ComposableArchitecture

@testable import AppFeature
@testable import LittleArxFeature

/// Extensions' popups opened with no tab (DEV-1371): "Open ‹extension›" in the command bar of a
/// main window and of the Little Arx launcher, for that window's profile only, and none in a
/// private window or an incognito launcher. Choosing one opens its popup through the engine with
/// no tab, for the profile it was listed for.
@MainActor
@Suite(.dependencies)
internal struct ExtensionPopupWithoutTabTests {
	private let work = Profile.ID(rawValue: UUID(0))
	private let home = Profile.ID(rawValue: UUID(100))
	private let homeSpace = Space.ID(rawValue: UUID(101))
	private let onePassword = "aeblfdkhhhdcdjpifhhbdiojplfjncoa"
	private let homeOnly = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

	// MARK: - The entry point is listed and filtered

	@Test
	internal func theMainWindowsCommandBarListsItsSpaceProfilesExtensions() async throws {
		let store = appStore(AppFeature.State(main: .init(
			organization: twoProfiles(),
			spaceID: IntegrationFeatureTests().fixture().spaces[0].id
		)))
		await store.send(.main(.ui(.openCommand(.commands)))).finish()

		let candidates = store.main.commandBar.candidates
		#expect(candidates.contains { $0.intent == .openExtensionPopup(extensionID: onePassword, profileID: work) })
		#expect(!candidates.contains { $0.intent == .openExtensionPopup(extensionID: homeOnly, profileID: home) })

		// Like Settings rows, it answers typed text only: ⌘K's full list of commands leaves it out.
		#expect(!store.main.commandBar.entries.contains { $0.presentation.id == "extension-popup-" + onePassword })

		// Found by its name and by "extension", never by unrelated text.
		await store.send(.main(.commandBar(.ui(.queryChanged("1pass"))))).finish()
		#expect(store.main.commandBar.entries.contains { $0.presentation.id == "extension-popup-" + onePassword })
		let row = try #require(store.main.commandBar.entries.first { $0.presentation.id == "extension-popup-" + onePassword })
		expectNoDifference(row.presentation.title, "Open 1Password")
		expectNoDifference(row.presentation.subtitle, "Extension")

		await store.send(.main(.commandBar(.ui(.queryChanged("extension"))))).finish()
		#expect(store.main.commandBar.entries.contains { $0.presentation.id == "extension-popup-" + onePassword })

		await store.send(.main(.commandBar(.ui(.queryChanged("zzzz-no-such-thing"))))).finish()
		#expect(!store.main.commandBar.entries.contains { $0.presentation.id == "extension-popup-" + onePassword })
	}

	@Test
	internal func aWindowOnAnotherProfilesSpaceListsThatProfilesExtensionsOnly() async throws {
		let store = appStore(AppFeature.State(main: .init(organization: twoProfiles(), spaceID: homeSpace)))
		await store.send(.main(.ui(.openCommand(.commands)))).finish()

		let candidates = store.main.commandBar.candidates
		#expect(candidates.contains { $0.intent == .openExtensionPopup(extensionID: homeOnly, profileID: home) })
		#expect(!candidates.contains { $0.intent == .openExtensionPopup(extensionID: onePassword, profileID: work) })
	}

	@Test
	internal func aPrivateWindowListsNoExtensions() async throws {
		let organization = twoProfiles()
		let store = appStore(AppFeature.State(main: .init(
			organization: organization,
			spaceID: organization.spaces[0].id,
			isPrivate: true
		)))
		await store.send(.main(.ui(.openCommand(.commands)))).finish()

		#expect(!store.main.commandBar.candidates.contains { entry in
			if case .openExtensionPopup = entry.intent { return true }
			return false
		})
	}

	@Test
	internal func theLauncherListsItsChosenProfilesExtensionsAndIncognitoNone() async throws {
		let store = launcherStore(AppFeature.State(main: .init(organization: twoProfiles(), spaceID: homeSpace)))
		let id = try await openLauncher(store)

		// The front window's space profile, as the launcher chooses it.
		var launcher = try #require(store.state.littleWindows[id: id])
		expectNoDifference(launcher.tab.profileID, home)
		#expect(launcher.commandBar.candidates.contains { $0.intent == .openExtensionPopup(extensionID: homeOnly, profileID: home) })
		#expect(!launcher.commandBar.candidates.contains { $0.intent == .openExtensionPopup(extensionID: onePassword, profileID: work) })

		// Another profile chosen in the picker lists that profile's.
		await store.send(.littleWindows(.element(id: id, action: .ui(.profilePickerToggled))))
		await store.send(.littleWindows(.element(id: id, action: .ui(.launcherProfileSelected(work)))))
		await store.skipReceivedActions(strict: false)
		launcher = try #require(store.state.littleWindows[id: id])
		#expect(launcher.commandBar.candidates.contains { $0.intent == .openExtensionPopup(extensionID: onePassword, profileID: work) })
		#expect(!launcher.commandBar.candidates.contains { $0.intent == .openExtensionPopup(extensionID: homeOnly, profileID: home) })

		// Incognito lists none.
		await store.send(.littleWindows(.element(id: id, action: .ui(.profilePickerToggled))))
		await store.send(.littleWindows(.element(id: id, action: .ui(.launcherIncognitoSelected))))
		await store.skipReceivedActions(strict: false)
		launcher = try #require(store.state.littleWindows[id: id])
		#expect(!launcher.commandBar.candidates.contains { entry in
			if case .openExtensionPopup = entry.intent { return true }
			return false
		})
	}

	// MARK: - Choosing it opens the popup with no tab, for its profile

	@Test
	internal func choosingItInTheMainWindowOpensThePopupWithNoTab() async throws {
		let opened = LockIsolated<[Opened]>([])
		let organization = twoProfiles()
		let store = appStore(
			AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id)),
			opened: opened
		)
		await store.send(.main(.ui(.openCommand(.commands)))).finish()
		await store.send(.main(.commandBar(.ui(.queryChanged("1Password"))))).finish()
		await store.send(.main(.commandBar(.ui(.selected("extension-popup-" + onePassword))))).finish()

		expectNoDifference(opened.value.map(\.profileID), [work])
		expectNoDifference(opened.value.map(\.extensionID), [onePassword])
	}

	@Test
	internal func choosingItInTheLauncherOpensThePopupAndClosesTheLauncher() async throws {
		let opened = LockIsolated<[Opened]>([])
		let store = launcherStore(
			AppFeature.State(main: .init(organization: twoProfiles(), spaceID: homeSpace)),
			opened: opened
		)
		let id = try await openLauncher(store)
		await store.send(.littleWindows(.element(id: id, action: .commandBar(.ui(.queryChanged("Home Vault"))))))
		await store.send(.littleWindows(.element(id: id, action: .commandBar(.ui(.selected("extension-popup-" + homeOnly))))))
		await store.skipReceivedActions(strict: false)

		expectNoDifference(opened.value.map(\.profileID), [home])
		expectNoDifference(opened.value.map(\.extensionID), [homeOnly])
		#expect(store.state.littleWindows[id: id] == nil || store.state.littleWindows[id: id]?.isClosing == true)
	}

	/// Profiles are sandboxes: a row listed for one profile never opens in a window that shows
	/// another one now.
	@Test
	internal func aRowForAnotherProfileOpensNothing() async throws {
		let opened = LockIsolated<[Opened]>([])
		let organization = twoProfiles()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.main.commandBar.isPresented = true
		let store = appStore(state, opened: opened)

		await store.send(.main(.delegate(.openExtensionPopup(home, extensionID: homeOnly)))).finish()
		#expect(opened.value.isEmpty)
		#expect(store.state.extensionPopupProfileID(store.main.id) == work)
	}

	// MARK: - Where it opens

	@Test
	internal func itHangsFromTheTopMiddleOfTheWindowsContent() {
		let frame = CGRect(x: 100, y: 200, width: 800, height: 600)
		let content = CGRect(x: 0, y: 0, width: 800, height: 572)
		expectNoDifference(
			ExtensionPopupAnchor.anchor(frame: frame, contentLayoutRect: content),
			CGPoint(x: 500, y: 772)
		)

		// A window whose content fills it: its top edge.
		expectNoDifference(
			ExtensionPopupAnchor.anchor(frame: frame, contentLayoutRect: .zero),
			CGPoint(x: 500, y: 800)
		)
	}

	@Test
	internal func withNoWindowItIsCentred() {
		expectNoDifference(ExtensionPopupAnchor.placement(for: nil), .centered)
	}

	// MARK: - Fixtures

	private struct Opened: Equatable, Sendable {
		var profileID: Profile.ID
		var extensionID: String
	}

	private var rows: CommandBarExtensionRows {
		.init { [work, home, onePassword, homeOnly] profileID in
			switch profileID {
			case work: [.init(extensionPopup: onePassword, named: "1Password", profileID: work)]
			case home: [.init(extensionPopup: homeOnly, named: "Home Vault", profileID: home)]
			default: []
			}
		}
	}

	private func twoProfiles() -> BrowserOrganization {
		var organization = IntegrationFeatureTests().fixture()
		organization.profiles.append(.init(id: home, name: "Home", searchEngine: .duckDuckGo))
		let homeTab = BrowserCore.Tab(
			id: .init(rawValue: UUID(102)),
			profileID: home,
			restoration: .init(title: "Recipes", url: URL(string: "https://home.example/")!)
		)
		organization.tabs.append(homeTab)
		organization.spaces.append(.init(id: homeSpace, profileID: home, name: "Home", unpinnedTabs: [homeTab.id]))
		return organization
	}

	private func appStore(
		_ state: AppFeature.State,
		opened: LockIsolated<[Opened]> = .init([])
	) -> StoreOf<AppFeature> {
		Store(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.events = { _ in .finished }
			$0.commandBarExtensionRows = rows
			$0.browserEngine.openExtensionPopupWithoutTab = { profileID, extensionID, _ throws(BrowserExtensionActionFailure) in
				opened.withValue { $0.append(.init(profileID: profileID, extensionID: extensionID)) }
			}
		}
	}

	private func launcherStore(
		_ state: AppFeature.State,
		opened: LockIsolated<[Opened]> = .init([])
	) -> TestStoreOf<AppFeature> {
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 500)
			$0.continuousClock = ImmediateClock()
			$0.commandBarExtensionRows = rows
			$0.browserEngine.openExtensionPopupWithoutTab = { profileID, extensionID, _ throws(BrowserExtensionActionFailure) in
				opened.withValue { $0.append(.init(profileID: profileID, extensionID: extensionID)) }
			}
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		return store
	}

	/// Opens a launcher with ⌥⌘A's action and presents its bar, as its window does when it appears.
	private func openLauncher(_ store: TestStoreOf<AppFeature>) async throws -> UUID {
		await store.send(.littleArx(.ui(.openLittleArx())))
		let id = try #require(store.state.littleWindows.last?.id)
		await store.send(.littleWindows(.element(id: id, action: .ui(.task))))
		await store.skipReceivedActions(strict: false)
		return id
	}
}
