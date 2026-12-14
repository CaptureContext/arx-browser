import BrowserCore
import BrowserEngineClient
import BrowserWorkspaceClient
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature
@testable import MainFeature

/// DEV-1020: Settings' dark pages mode, and the Dark Page command and site menu switch.
@Suite(.dependencies)
@MainActor
internal struct DarkPagesTests {
	@Test
	internal func theModeSavesOnlyWhileDarkPagesAreAvailable() async {
		let (unavailable, document) = Self.state(available: false)
		let store = TestStore(initialState: unavailable) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.settings(.appearance(.ui(.darkPages(.always)))))
		#expect(store.state.settings.general.darkPages == .off)
		#expect(!store.state.main.darkPagesOffered)

		let (available, availableDocument) = Self.state(available: true)
		let offered = TestStore(initialState: available) { AppFeature() } withDependencies: {
			$0.workspaceDocument = availableDocument
		}
		offered.exhaustivity = .off(showSkippedAssertions: false)

		await offered.send(.settings(.appearance(.ui(.darkPages(.withTheme)))))
		#expect(availableDocument.preferences.darkPages == .withTheme)
		#expect(offered.state.main.darkPagesOffered)
		#expect(offered.state.main.commandCandidates.contains { $0.intent == .command(.darkPage) })

		await offered.send(.settings(.appearance(.ui(.darkPages(.off)))))
		#expect(!offered.state.main.darkPagesOffered)
		#expect(!offered.state.main.commandCandidates.contains { $0.intent == .command(.darkPage) })
	}

	@Test
	internal func theCommandTurnsThePagesSiteOffAndBackOnInItsProfile() async throws {
		let (state, document) = Self.state(available: true, mode: .always)
		let profileID = try #require(state.workspace.profiles.first?.id)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.uuid = .incrementing
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.ui(.command(.darkPage, .window(state.main.id))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == ["capturecontext.dev"])
		#expect(store.state.main.siteMenuContext?.darkPage == false)

		await store.send(.ui(.command(.darkPage, .window(state.main.id))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == nil)
		#expect(store.state.main.siteMenuContext?.darkPage == true)
	}

	@Test
	internal func whileOffTheCommandAndTheSwitchAreAbsent() async throws {
		let (state, document) = Self.state(available: true, mode: .off)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.ui(.command(.darkPage, .window(state.main.id))))
		#expect(store.state.workspace.profiles.allSatisfy { $0.darkPagesOffSites == nil })
		#expect(store.state.main.siteMenuContext?.darkPage == nil)
	}

	@Test
	internal func theSwitchFollowsTheCommandWhileTheMenuStaysOpen() async throws {
		var (state, document) = Self.state(available: true, mode: .always)
		let profileID = try #require(state.workspace.profiles.first?.id)

		// The site menu is open over the page.
		state.main.siteMenu.context = state.main.siteMenuContext
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.uuid = .incrementing
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.ui(.command(.darkPage, .window(state.main.id))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == ["capturecontext.dev"])

		// The menu's switch shows off now; turning it back on reaches the profile.
		await store.send(.main(.ui(.siteMenu(.setDarkPage(true)))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == nil)
	}

	@Test
	internal func theSwitchDoesNothingOnceTheMenusPageIsAnotherProfiles() async throws {
		var (state, document) = Self.state(available: true, mode: .always)

		// The menu opened over the same address in another profile's tab.
		state.main.siteMenu.context = state.main.siteMenuContext
		state.main.siteMenu.context?.profileID = .init(rawValue: UUID())
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.main(.ui(.siteMenu(.setDarkPage(false)))))
		#expect(store.state.workspace.profiles.allSatisfy { $0.darkPagesOffSites == nil })
	}

	/// A WebKit page is darkened by Arx's own stylesheet (DEV-1369), so it has the switch and the
	/// command, which turn its site off as on a Chromium page.
	@Test
	internal func aWebKitPageHasTheSwitchAndTheCommand() async throws {
		var (state, document) = Self.state(available: true, mode: .always)
		let tab = try #require(state.main.viewer.item.tab)
		state.main.viewer.item.navigation = .init(url: tab.restoration.url, engine: .webKit)
		#expect(state.main.commandContext.darkPagesOffered)
		#expect(BrowserCommand.darkPage.isEnabled(in: state.main.commandContext))
		let profileID = try #require(state.workspace.profiles.first?.id)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.uuid = .incrementing
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		#expect(store.state.main.siteMenuContext?.darkPage == true)
		await store.send(.ui(.command(.darkPage, .window(state.main.id))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == ["capturecontext.dev"])
		#expect(store.state.main.siteMenuContext?.darkPage == false)
	}

	/// DEV-1505 round 3: the site menu's Page look. Light is the profile's off site, as the switch
	/// sets it; Dark goes to the site's Boost and takes the off site away.
	@Test
	internal func thePageLookSetsLightInTheProfileAndDarkInTheBoost() async throws {
		var (state, document) = Self.state(available: true, mode: .withTheme, transparent: true)
		let profileID = try #require(state.workspace.profiles.first?.id)
		state.main.siteMenu.context = state.main.siteMenuContext
		let row = try #require(state.main.siteMenu.context?.pageLook)
		#expect(!row.isLight)
		#expect(row.lightSite == "capturecontext.dev")
		let kept = LockIsolated<[(String, BrowserPageLook?)]>([])
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.uuid = .incrementing
			$0.browserEngine.setPageLook = { _, site, look in
				kept.withValue { $0.append((site, look)) }
				return true
			}
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.main(.ui(.siteMenu(.setPageLook(.light)))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == ["capturecontext.dev"])
		#expect(store.state.main.siteMenu.menu?.pageLook?.site == .light)

		await store.send(.main(.ui(.siteMenu(.setPageLook(.dark)))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == nil)
		#expect(store.state.main.siteMenu.storedPageLook == .dark)
		#expect(kept.value.map(\.1) == [nil, .dark])
	}

	/// DEV-1505 round 7: with transparent pages, Settings' Website appearance sets Dark pages'
	/// mode and whether sites are transparent by default; Dark ones need dark pages, and with the
	/// flag off it changes nothing.
	@Test
	internal func websiteAppearanceSetsTheModeAndTheDefault() async {
		let (state, document) = Self.state(available: true, transparent: true)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.settings(.appearance(.ui(.websiteAppearance(.dark)))))
		#expect(document.preferences.darkPages == .always)
		#expect(!document.preferences.transparentPagesByDefault)
		#expect(!store.state.main.transparentPagesByDefault)

		await store.send(.settings(.appearance(.ui(.websiteAppearance(.light)))))
		#expect(document.preferences.darkPages == .off)
		#expect(!document.preferences.transparentPagesByDefault)

		await store.send(.settings(.appearance(.ui(.websiteAppearance(.transparent)))))
		#expect(document.preferences.darkPages == .withTheme)
		#expect(document.preferences.transparentPagesByDefault)
		#expect(store.state.main.transparentPagesByDefault)
		#expect(WebsiteAppearance(darkPages: .always, transparentByDefault: false) == .dark)
		#expect(WebsiteAppearance(darkPages: .off, transparentByDefault: true) == .transparent)

		// Without dark pages, only Light and Transparent.
		let (noDark, noDarkDocument) = Self.state(available: false, transparent: true)
		let light = TestStore(initialState: noDark) { AppFeature() } withDependencies: {
			$0.workspaceDocument = noDarkDocument
		}
		light.exhaustivity = .off(showSkippedAssertions: false)
		await light.send(.settings(.appearance(.ui(.websiteAppearance(.dark)))))
		#expect(noDarkDocument.preferences.transparentPagesByDefault)
		await light.send(.settings(.appearance(.ui(.websiteAppearance(.light)))))
		#expect(!noDarkDocument.preferences.transparentPagesByDefault)
		#expect(noDarkDocument.preferences.darkPages == .off)

		// With the flag off, nothing.
		let (off, offDocument) = Self.state(available: true)
		let hidden = TestStore(initialState: off) { AppFeature() } withDependencies: {
			$0.workspaceDocument = offDocument
		}
		hidden.exhaustivity = .off(showSkippedAssertions: false)
		await hidden.send(.settings(.appearance(.ui(.websiteAppearance(.light)))))
		#expect(offDocument.preferences.transparentPagesByDefault)
	}

	/// DEV-1505 round 7: the site menu's Page look shows only with transparent pages, Automatic
	/// naming what Website appearance gives the site; with the flag off, dark pages keep their
	/// switch.
	@Test
	internal func thePageLookShowsOnlyWithTransparentPages() async throws {
		var (state, _) = Self.state(available: true, mode: .always)
		#expect(state.main.siteMenuContext?.pageLook == nil)
		#expect(state.main.siteMenuContext?.darkPage == true)

		(state, _) = Self.state(available: true, mode: .always, transparent: true)
		#expect(try #require(state.main.siteMenuContext?.pageLook).automatic == .transparent)

		state.settings.$general.withLock { $0.transparentPagesByDefault = false }
		state.reconcileDarkPages()
		#expect(try #require(state.main.siteMenuContext?.pageLook).automatic == .dark)
	}

	private static func state(
		available: Bool,
		mode: DarkPagesMode = .off,
		transparent: Bool = false
	) -> (AppFeature.State, WorkspaceDocument) {
		let organization = IntegrationFeatureTests().fixture()
		let document = WorkspaceDocument.unsaved()
		document.updatePreferences(requestsSave: false) { $0.darkPages = mode }
		var state = withDependencies {
			$0.workspaceDocument = document
		} operation: {
			AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		}

		// The window shows its selected tab's page.
		if let tab = state.main.sidebar.selectedTab {
			state.main.viewer.item.tab = tab
			state.main.viewer.item.navigation = .init(url: tab.restoration.url)
		}
		state.settings.appearance.darkPagesAvailable = available
		state.settings.appearance.transparentPagesAvailable = transparent
		state.reconcileDarkPages()
		return (state, document)
	}
}
