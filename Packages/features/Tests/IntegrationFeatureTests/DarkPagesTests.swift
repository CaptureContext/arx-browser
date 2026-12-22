import BrowserCore
import BrowserEngineClient
import BrowserWorkspaceClient
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature
@testable import MainFeature

/// DEV-1020, DEV-1562: Settings' Website appearance, the Dark Page
/// command, and the site menu's switch, Page look and Transparency.
@Suite(.dependencies)
@MainActor
internal struct DarkPagesTests {
	@Test
	internal func aLookSavesOnlyWhileThisArxCanShowIt() async throws {
		let (unavailable, document) = Self.state(available: false)
		let store = TestStore(initialState: unavailable) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.settings(.appearance(.ui(.pageLook(.dark)))))
		#expect(document.preferences.darkPages == .off)
		#expect(document.preferences.pageLook == .original)
		#expect(!store.state.main.darkPagesOffered)

		let (available, availableDocument) = Self.state(available: true)
		let offered = TestStore(initialState: available) { AppFeature() } withDependencies: {
			$0.workspaceDocument = availableDocument
		}
		offered.exhaustivity = .off(showSkippedAssertions: false)

		// System is what Dark pages' With the theme was, and is that to an older Arx.
		await offered.send(.settings(.appearance(.ui(.pageLook(.system)))))
		#expect(availableDocument.preferences.pageLook == .system)
		#expect(availableDocument.preferences.pageLookOnThisMac == .system)
		#expect(availableDocument.preferences.darkPages == .withTheme)
		#expect(offered.state.main.darkPagesOffered)
		#expect(offered.state.main.defaultPageLook == .system)
		#expect(offered.state.main.commandCandidates.contains { $0.intent == .command(.darkPage) })

		// Light, on an engine that can't lighten, isn't this Arx's.
		await offered.send(.settings(.appearance(.ui(.pageLook(.light)))))
		#expect(availableDocument.preferences.pageLook == .system)

		await offered.send(.settings(.appearance(.ui(.pageLook(.original)))))
		#expect(availableDocument.preferences.darkPages == .off)
		#expect(!offered.state.main.darkPagesOffered)
		#expect(!offered.state.main.commandCandidates.contains { $0.intent == .command(.darkPage) })
	}

	/// DEV-1562: every look saves with the mode an Arx 0.5.0 on another Mac reads it as, and
	/// leaves the Transparent websites an earlier build saved as it was.
	@Test(arguments: SitePageLook.allCases)
	internal func everyLookSavesWithWhatAnOlderArxReads(_ look: SitePageLook) async throws {
		var (state, document) = Self.state(available: true, transparent: true)
		state.settings.appearance.lightPagesAvailable = true
		state.reconcileDarkPages()
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		// Another look first, so choosing this one is a change.
		await store.send(.settings(.appearance(.ui(.pageLook(look == .dark ? .light : .dark)))))
		await store.send(.settings(.appearance(.ui(.pageLook(look)))))
		#expect(document.preferences.pageLook == look)
		#expect(document.preferences.darkPages == look.darkPagesMode)
		#expect(!document.preferences.transparentPagesByDefault)
		#expect(store.state.settings.appearance.pageLook == look)
		#expect(store.state.main.defaultPageLook == look)
		#expect(store.state.main.darkPagesOffered == (look.darkPagesMode != .off))
	}

	@Test
	internal func theCommandTurnsThePagesSiteOffAndBackOnInItsProfile() async throws {
		let (state, document) = Self.state(available: true, look: .dark)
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
	internal func underOriginalTheCommandAndTheSwitchAreAbsent() async throws {
		let (state, document) = Self.state(available: true, look: .original)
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
		var (state, document) = Self.state(available: true, look: .dark)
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
		var (state, document) = Self.state(available: true, look: .dark)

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
		var (state, document) = Self.state(available: true, look: .dark)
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

	/// DEV-1505, 23 Dec 2026: there's no Transparent websites, so the site menu's Transparency
	/// names Off as Default, whatever an earlier build saved; and while Website appearance is
	/// Original, Page look's Default names System for a transparent site, following Transparency
	/// as it's switched. Another look is Default whatever Transparency does.
	@Test
	internal func pageLooksDefaultFollowsTheSitesTransparency() async throws {
		var (state, document) = Self.state(available: true, transparent: true) {
			$0.pageLookPreference.choose(.original)
			$0.transparentPagesByDefault = true
		}
		state.main.siteMenu.context = state.main.siteMenuContext
		#expect(document.preferences.transparentPagesByDefault)
		#expect(state.main.siteMenu.menu?.pageTransparency == .init(site: nil, automatic: .off))
		#expect(state.main.siteMenu.menu?.pageLook?.automatic == .original)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.browserEngine.setPageTransparency = { _, _, _ in true }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.main(.ui(.siteMenu(.setPageTransparency(.on)))))
		#expect(store.state.main.siteMenu.menu?.pageLook?.automatic == .system)
		#expect(store.state.main.siteMenu.menu?.pageLook?.site == nil)
		await store.send(.main(.ui(.siteMenu(.setPageTransparency(.off)))))
		#expect(store.state.main.siteMenu.menu?.pageLook?.automatic == .original)
		await store.send(.main(.ui(.siteMenu(.setPageTransparency(nil)))))
		#expect(store.state.main.siteMenu.menu?.pageLook?.automatic == .original)

		// A parent domain's On is what Default gives.
		var inherited = store.state
		inherited.main.siteMenu.inheritedPageTransparency = .on
		#expect(inherited.main.siteMenu.menu?.pageTransparency == .init(site: nil, automatic: .on))
		#expect(inherited.main.siteMenu.menu?.pageLook?.automatic == .system)
		inherited.main.siteMenu.storedPageTransparency = .off
		#expect(inherited.main.siteMenu.menu?.pageLook?.automatic == .original)

		// With another look, Default is that look, transparent or not.
		await store.send(.settings(.appearance(.ui(.pageLook(.dark)))))
		await store.send(.main(.ui(.siteMenu(.setPageTransparency(.on)))))
		var dark = store.state
		dark.main.siteMenu.context = dark.main.siteMenuContext
		#expect(dark.main.siteMenu.menu?.pageLook?.automatic == .dark)
		// The saved Transparent websites is kept as it was.
		#expect(document.preferences.transparentPagesByDefault)

		// Without transparent pages there's no Transparency, and no look changes.
		var (off, _) = Self.state(available: true)
		off.main.siteMenu.context = off.main.siteMenuContext
		off.main.siteMenu.storedPageTransparency = .on
		#expect(off.main.siteMenu.menu?.pageTransparency == nil)
		#expect(off.main.siteMenu.menu?.pageLook?.automatic == .original)
	}

	/// DEV-1562: the site menu's Transparency goes to the site's Boost, On, Off or Default, and
	/// touches neither the site's look nor the profile.
	@Test
	internal func theSitesTransparencyGoesToItsBoostApartFromItsLook() async throws {
		var (state, document) = Self.state(available: true, look: .system, transparent: true)
		state.main.siteMenu.context = state.main.siteMenuContext
		state.main.siteMenu.storedPageLook = .dark
		let row = try #require(state.main.siteMenu.context?.pageTransparency)
		// There's no Transparent websites since 23 Dec 2026: Default (Off).
		#expect(row.automatic == .off)
		#expect(state.main.siteMenu.menu?.pageTransparency == .init(site: nil, automatic: .off))
		let kept = LockIsolated<[(String, SitePageTransparency?)]>([])
		let looks = LockIsolated<Int>(0)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.browserEngine.setPageTransparency = { _, site, transparency in
				kept.withValue { $0.append((site, transparency)) }
				return true
			}
			$0.browserEngine.setPageLook = { _, _, _ in
				looks.withValue { $0 += 1 }
				return true
			}
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.main(.ui(.siteMenu(.setPageTransparency(.off)))))
		#expect(store.state.main.siteMenu.menu?.pageTransparency?.site == .off)
		await store.send(.main(.ui(.siteMenu(.setPageTransparency(.on)))))
		await store.send(.main(.ui(.siteMenu(.setPageTransparency(nil)))))
		#expect(store.state.main.siteMenu.menu?.pageTransparency?.site == nil)
		#expect(kept.value.map(\.0) == ["capturecontext.dev", "capturecontext.dev", "capturecontext.dev"])
		#expect(kept.value.map(\.1) == [.off, .on, nil])

		// The look is as it was, and nothing was saved to the profile.
		#expect(looks.value == 0)
		#expect(store.state.main.siteMenu.menu?.pageLook?.site == .dark)
		#expect(store.state.workspace.profiles.allSatisfy { $0.darkPagesOffSites == nil })
	}

	/// DEV-1562: the Transparency row is there with transparent pages, whatever dark pages do,
	/// and the Page look row with dark pages, whatever transparent pages do.
	@Test
	internal func theTwoRowsShowApart() async throws {
		var (state, _) = Self.state(available: true, look: .dark)
		#expect(state.main.siteMenuContext?.pageLook != nil)
		#expect(state.main.siteMenuContext?.pageTransparency == nil)

		(state, _) = Self.state(available: false, transparent: true)
		#expect(state.main.siteMenuContext?.pageLook == nil)
		#expect(state.main.siteMenuContext?.pageTransparency?.automatic == .off)

		(state, _) = Self.state(available: true, look: .dark, transparent: true)
		#expect(state.main.siteMenuContext?.pageLook != nil)
		#expect(state.main.siteMenuContext?.pageTransparency != nil)

		(state, _) = Self.state(available: false)
		#expect(state.main.siteMenuContext?.pageLook == nil)
		#expect(state.main.siteMenuContext?.pageTransparency == nil)
	}

	/// DEV-1505 round 3, DEV-1562: the site menu's Page look. Original is the profile's off site,
	/// as the switch sets it; every other look goes to the site's Boost and takes the off site away.
	@Test
	internal func thePageLookSetsOriginalInTheProfileAndTheOthersInTheBoost() async throws {
		var (state, document) = Self.state(available: true, look: .system, transparent: true)
		let profileID = try #require(state.workspace.profiles.first?.id)
		state.main.siteMenu.context = state.main.siteMenuContext
		let row = try #require(state.main.siteMenu.context?.pageLook)
		#expect(!row.isOriginal)
		#expect(row.originalSite == "capturecontext.dev")
		let kept = LockIsolated<[(String, SitePageLook?)]>([])
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.workspaceDocument = document
			$0.uuid = .incrementing
			$0.browserEngine.setPageLook = { _, site, look in
				kept.withValue { $0.append((site, look)) }
				return true
			}
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.main(.ui(.siteMenu(.setPageLook(.original)))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == ["capturecontext.dev"])
		#expect(store.state.main.siteMenu.menu?.pageLook?.site == .original)

		await store.send(.main(.ui(.siteMenu(.setPageLook(.dark)))))
		await store.receive(\.delegate.save)
		#expect(store.state.workspace.profiles[id: profileID]?.darkPagesOffSites == nil)
		#expect(store.state.main.siteMenu.storedPageLook == .dark)
		#expect(store.state.main.siteMenu.menu?.pageLook?.site == .dark)

		// From one Boost look to another, the profile has nothing to save.
		await store.send(.main(.ui(.siteMenu(.setPageLook(.system)))))
		#expect(store.state.main.siteMenu.storedPageLook == .system)

		// Default clears the Boost's look.
		await store.send(.main(.ui(.siteMenu(.setPageLook(nil)))))
		#expect(store.state.main.siteMenu.storedPageLook == nil)
		#expect(store.state.main.siteMenu.menu?.pageLook?.site == nil)

		// Light isn't this engine's to show, so the row doesn't take it.
		await store.send(.main(.ui(.siteMenu(.setPageLook(.light)))))
		#expect(kept.value.map(\.1) == [nil, .dark, .system, nil])
	}

	/// DEV-1562: the row lists the looks this Arx can show, Light only on an engine that
	/// lightens; Default names Website appearance as this Arx shows it. Transparent pages add
	/// no look.
	@Test
	internal func thePageLookListsTheLooksThisArxCanShow() async throws {
		// Dark pages alone, as Arx 0.6.0's engine has them.
		var (state, _) = Self.state(available: true, look: .dark)
		var row = try #require(state.main.siteMenuContext?.pageLook)
		#expect(row.automatic == .dark)
		#expect(SitePageLook.offered(row.availability) == [.original, .dark, .system])
		#expect(state.main.siteMenuContext?.darkPage == true)

		// With transparent pages: the same looks.
		(state, _) = Self.state(available: true, look: .dark, transparent: true)
		row = try #require(state.main.siteMenuContext?.pageLook)
		#expect(SitePageLook.offered(row.availability) == [.original, .dark, .system])

		// On an engine that lightens, every look.
		state.settings.appearance.lightPagesAvailable = true
		state.reconcileDarkPages()
		row = try #require(state.main.siteMenuContext?.pageLook)
		#expect(SitePageLook.offered(row.availability) == SitePageLook.allCases)

		// Without dark pages: one look, so no row.
		(state, _) = Self.state(available: false, transparent: true)
		#expect(state.main.siteMenuContext?.pageLook == nil)
	}

	/// DEV-1562: a look this Arx can't show now is kept, and shown as the one the site gets:
	/// Light on an engine that can't lighten is Original, and comes back with one that can.
	@Test
	internal func aLookOutOfReachIsKeptAndShownAsTheOneTheSiteGets() async throws {
		var (state, document) = Self.state(available: true, look: .light)
		#expect(document.preferences.pageLook == .light)
		#expect(state.settings.appearance.pageLook == .light)
		#expect(state.settings.appearance.pageLook.available(state.settings.appearance.pageLooks) == .original)
		#expect(state.main.defaultPageLook == .light)
		#expect(try #require(state.main.siteMenuContext?.pageLook).automatic == .original)
		#expect(!state.main.darkPagesOffered)

		// A site's own Light shows as Original too.
		state.main.siteMenu.context = state.main.siteMenuContext
		state.main.siteMenu.storedPageLook = .light
		#expect(state.main.siteMenu.menu?.pageLook?.site == .original)
		#expect(state.main.siteMenu.storedPageLook == .light)

		// On an engine that lightens.
		state.settings.appearance.lightPagesAvailable = true
		state.reconcileDarkPages()
		state.main.siteMenu.context = state.main.siteMenuContext
		#expect(try #require(state.main.siteMenuContext?.pageLook).automatic == .light)
		#expect(state.main.siteMenu.menu?.pageLook?.site == .light)
	}

	/// DEV-1562: a Transparency chosen while transparent pages are on is kept while they're off,
	/// in Settings and for a site, and is there again when they come back.
	@Test
	internal func transparencyIsKeptWhileTransparentPagesAreOff() async throws {
		var (state, document) = Self.state(available: true, look: .dark, transparent: true) {
			$0.pageLookPreference.choose(.dark)
		}
		state.main.siteMenu.context = state.main.siteMenuContext
		state.main.siteMenu.storedPageTransparency = .on
		#expect(state.main.siteMenu.menu?.pageTransparency == .init(site: .on, automatic: .off))

		state.settings.appearance.transparentPagesAvailable = false
		state.reconcileDarkPages()
		state.main.siteMenu.context = state.main.siteMenuContext
		#expect(state.main.siteMenu.menu?.pageTransparency == nil)
		#expect(!document.preferences.transparentPagesByDefault)
		#expect(state.main.siteMenu.storedPageTransparency == .on)

		// The look is untouched by any of it.
		#expect(state.settings.appearance.pageLook == .dark)
		#expect(try #require(state.main.siteMenuContext?.pageLook).automatic == .dark)

		state.settings.appearance.transparentPagesAvailable = true
		state.reconcileDarkPages()
		state.main.siteMenu.context = state.main.siteMenuContext
		#expect(state.main.siteMenu.menu?.pageTransparency == .init(site: .on, automatic: .off))
	}

	/// DEV-1562: what Settings shows on update, for every value an older Arx left: Arx 0.5.0's
	/// three modes, and the builds before 0.6.0 that added sites transparent by default. The
	/// mode is the look; transparent by default is kept but makes no site transparent since 23 Dec
	/// 2026, so Transparency's Default is Off and the look's Default is the look.
	@Test(arguments: [
		(DarkPagesMode.off, false, false, SitePageLook.original),
		(.withTheme, false, false, .system),
		(.always, false, false, .dark),
		(.off, true, false, .original),
		(.withTheme, true, false, .system),
		(.always, true, false, .dark),
		(.off, false, true, .original),
		(.withTheme, false, true, .system),
		(.always, false, true, .dark),
		(.off, true, true, .original),
		(.withTheme, true, true, .system),
		(.always, true, true, .dark),
	])
	internal func anOlderArxsSettingsShowAsTheLookAndTransparencyTheyWere(
		_ darkPages: DarkPagesMode,
		_ transparentByDefault: Bool,
		_ transparentPages: Bool,
		_ look: SitePageLook
	) async throws {
		let (state, _) = Self.state(available: true, transparent: transparentPages) {
			$0.darkPages = darkPages
			$0.transparentPagesByDefault = transparentByDefault
		}
		#expect(state.settings.appearance.pageLook == look)
		#expect(state.main.defaultPageLook == look)
		#expect(state.main.darkPagesOffered == (look.darkPagesMode != .off))
		#expect(state.main.siteMenuContext?.pageTransparency?.automatic == (transparentPages ? .off : nil))
		var menu = state
		menu.main.siteMenu.context = menu.main.siteMenuContext
		#expect(menu.main.siteMenu.menu?.pageLook?.automatic == look)
	}

	private static func state(
		available: Bool,
		look: SitePageLook = .original,
		transparent: Bool = false,
		preferences: ((inout BrowserPreferences) -> Void)? = nil
	) -> (AppFeature.State, WorkspaceDocument) {
		let organization = IntegrationFeatureTests().fixture()
		let document = WorkspaceDocument.unsaved()
		document.updatePreferences(requestsSave: false) {
			if let preferences {
				preferences(&$0)
			} else {
				$0.pageLookPreference.choose(look)
			}
		}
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
