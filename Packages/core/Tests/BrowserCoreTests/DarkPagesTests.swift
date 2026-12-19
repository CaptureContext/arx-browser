import BrowserCore
import Foundation
import Testing

/// DEV-1020: when pages are darkened, and the sites a profile keeps as they are.
internal struct DarkPagesTests {
	@Test
	internal func theModeFollowsTheWindowsOnlyWithTheTheme() async throws {
		#expect(!DarkPagesMode.off.isActive(appearanceIsDark: true))
		#expect(DarkPagesMode.withTheme.isActive(appearanceIsDark: true))
		#expect(!DarkPagesMode.withTheme.isActive(appearanceIsDark: false))
		#expect(DarkPagesMode.always.isActive(appearanceIsDark: false))
	}

	@Test
	internal func aConfigurationCarriesEachProfilesSitesWhetherOrNotActive() async throws {
		let work: Profile = .init(id: .init(rawValue: UUID()), name: "Work", darkPagesOffSites: ["figma.com"])
		let home: Profile = .init(id: .init(rawValue: UUID()), name: "Home")

		let active: DarkPagesConfiguration = .init(look: .dark, appearanceIsDark: false, profiles: [work, home])
		#expect(active.isActive)
		#expect(active.offSites(for: work.id) == ["figma.com"])
		#expect(active.offSites(for: home.id).isEmpty)

		// Inactive, the off sites still come: they're Original, which transparent pages keep opaque.
		let inactive: DarkPagesConfiguration = .init(look: .original, appearanceIsDark: false, profiles: [work, home])
		#expect(!inactive.isActive)
		#expect(inactive.offSites(for: work.id) == ["figma.com"])
		#expect(!inactive.darkens(URL(string: "https://news.example")!, in: home.id))
	}

	@Test
	internal func pageLooksDecideWhatIsDarkAndWhatStaysOpaque() async throws {
		let profile: Profile.ID = .init(rawValue: UUID())
		let work: Profile = .init(id: profile, name: "Work", darkPagesOffSites: ["figma.com"])
		let looks: [Profile.ID: [String: SitePageLook]] = [
			profile: ["railway.com": .dark, "figma.com": .dark, "linear.app": .transparent],
		]

		// Dark windows: Dark and Transparent sites are dark whatever the default; Original wins.
		let dark: DarkPagesConfiguration = .init(look: .original, appearanceIsDark: true, profiles: [work], siteLooks: looks)
		#expect(!dark.isActive)
		#expect(dark.darkensAny(in: profile))
		#expect(dark.darkens(URL(string: "https://railway.com/project")!, in: profile))
		#expect(dark.darkens(URL(string: "https://docs.railway.com")!, in: profile))
		#expect(dark.darkens(URL(string: "https://linear.app")!, in: profile))
		#expect(!dark.darkens(URL(string: "https://figma.com")!, in: profile))
		#expect(!dark.darkens(URL(string: "https://news.example")!, in: profile))
		#expect(Set(dark.opaqueSites(for: profile)) == ["figma.com", "railway.com"])
		#expect(dark.transparentSites(for: profile) == ["linear.app"])

		// Light windows: a Transparent site is never dark, even while the default is Dark.
		let light: DarkPagesConfiguration = .init(look: .dark, appearanceIsDark: false, profiles: [work], siteLooks: looks)
		#expect(light.darkens(URL(string: "https://railway.com")!, in: profile))
		#expect(!light.darkens(URL(string: "https://linear.app")!, in: profile))
		#expect(light.tone(of: URL(string: "https://linear.app")!, in: profile) == .light)
		#expect(light.darkens(URL(string: "https://news.example")!, in: profile))
		#expect(Set(light.opaqueSites(for: profile)) == ["figma.com", "railway.com"])
	}

	/// DEV-1505 round 7: with a default look that isn't transparent, only the transparent sites
	/// are, Original winning; with a transparent one, every site is and none is listed.
	@Test
	internal func theDefaultLookListsTheTransparentSites() async throws {
		let profile: Profile.ID = .init(rawValue: UUID())
		let work: Profile = .init(id: profile, name: "Work", darkPagesOffSites: ["figma.com"])
		let looks: [Profile.ID: [String: SitePageLook]] = [profile: ["linear.app": .transparent, "figma.com": .transparent]]

		let opaque: DarkPagesConfiguration = .init(look: .system, appearanceIsDark: true, profiles: [work], siteLooks: looks)
		#expect(!opaque.transparentByDefault)
		#expect(opaque.transparentSites(for: profile) == ["linear.app"])

		let everywhere: DarkPagesConfiguration = .init(look: .transparent, appearanceIsDark: true, profiles: [work], siteLooks: looks)
		#expect(everywhere.transparentByDefault)
		#expect(everywhere.transparentSites(for: profile).isEmpty)
	}

	@Test
	internal func aSiteTurnedOffStaysLightWithItsSubdomains() async throws {
		let profile: Profile.ID = .init(rawValue: UUID())
		let configuration: DarkPagesConfiguration = .init(isActive: true, offSites: [profile: ["figma.com"]])

		#expect(configuration.darkens(URL(string: "https://news.example/a")!, in: profile))
		#expect(!configuration.darkens(URL(string: "https://www.figma.com/file/1")!, in: profile))
		#expect(!configuration.darkens(URL(string: "https://help.figma.com")!, in: profile))
		#expect(configuration.darkens(URL(string: "https://notfigma.com")!, in: profile))
		// Only web pages: Arx's own pages and files keep their look.
		#expect(!configuration.darkens(URL(string: "file:///tmp/a.html")!, in: profile))
		#expect(!DarkPagesConfiguration.off.darkens(URL(string: "https://news.example")!, in: profile))
	}

	/// DEV-1562: a site's own tone decides before the default, and Original before both.
	@Test
	internal func aSitesToneWinsOverTheDefault() async throws {
		let profile: Profile.ID = .init(rawValue: UUID())
		let configuration: DarkPagesConfiguration = .init(
			isActive: true,
			offSites: [profile: ["figma.com"]],
			onSites: [profile: ["figma.com", "railway.com"]],
			lightSites: [profile: ["notes.example", "railway.com"]]
		)

		#expect(configuration.tone(of: URL(string: "https://figma.com")!, in: profile) == .original)
		#expect(configuration.tone(of: URL(string: "https://railway.com")!, in: profile) == .dark)
		#expect(configuration.tone(of: URL(string: "https://app.notes.example")!, in: profile) == .light)
		#expect(configuration.tone(of: URL(string: "https://news.example")!, in: profile) == .dark)
		#expect(configuration.tone(of: URL(string: "arx://settings")!, in: profile) == .original)

		let lightening: DarkPagesConfiguration = .init(isActive: false, lightensByDefault: true)
		#expect(lightening.tone(of: URL(string: "https://news.example")!, in: profile) == .light)
		#expect(lightening.tonesAny(in: profile))
		#expect(!lightening.darkensAny(in: profile))
	}

	@Test
	internal func theProfileKeepsItsSitesSortedAndOnce() async throws {
		let id: Profile.ID = .init(rawValue: UUID())
		let organization: BrowserOrganization = .init(
			profiles: [.init(id: id, name: "Default")],
			spaces: [.init(id: .init(rawValue: UUID()), profileID: id, name: "Home")]
		)

		var changed: BrowserOrganization = try organization.applying(.setDarkPageSite(id, site: "https://www.Figma.com/file", off: true), uuid: UUID.init)
		changed = try changed.applying(.setDarkPageSite(id, site: "docs.example", off: true), uuid: UUID.init)
		changed = try changed.applying(.setDarkPageSite(id, site: "figma.com", off: true), uuid: UUID.init)
		#expect(changed.profiles[id: id]?.darkPagesOffSites == ["docs.example", "figma.com"])

		changed = try changed.applying(.setDarkPageSite(id, site: "docs.example", off: false), uuid: UUID.init)
		changed = try changed.applying(.setDarkPageSite(id, site: "figma.com", off: false), uuid: UUID.init)
		#expect(changed.profiles[id: id]?.darkPagesOffSites == nil)

		// Turning a subdomain back on also turns its parent's entry off.
		changed = try changed.applying(.setDarkPageSite(id, site: "figma.com", off: true), uuid: UUID.init)
		changed = try changed.applying(.setDarkPageSite(id, site: "https://help.figma.com", off: false), uuid: UUID.init)
		#expect(changed.profiles[id: id]?.darkPagesOffSites == nil)

		#expect(throws: OrganizationChangeError.invalidSite) {
			try organization.applying(.setDarkPageSite(id, site: "about:blank", off: true), uuid: UUID.init)
		}
	}

	@Test
	internal func aSavedBindingOnTheNewShortcutStillValidates() async throws {
		let shortcut: KeyboardShortcut = try #require(BrowserCommand.darkPage.shortcut)
		var bindings: [ShortcutBinding] = []
		bindings.addShortcut(shortcut, for: .reload)

		var preferences: BrowserPreferences = .init()
		preferences.keyboardShortcuts = bindings
		try preferences.validateKeyboardShortcuts()
		#expect(preferences.keyboardShortcuts.command(for: shortcut) == .reload)
		#expect(preferences.keyboardShortcuts.shortcut(for: .darkPage) == nil)
	}

	@Test
	internal func preferencesDefaultToOffAndReadAnUnknownModeAsOff() async throws {
		#expect(BrowserPreferences().darkPages == .off)

		var preferences: BrowserPreferences = .init()
		preferences.pageLookPreference.choose(.dark)
		let saved: Data = try JSONEncoder().encode(preferences)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: saved).darkPages == .always)

		var object: [String: Any] = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
		object["darkPages"] = "sepia"
		let newer: Data = try JSONSerialization.data(withJSONObject: object)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: newer).darkPages == .off)
	}

	/// DEV-1141: agents still read and set the mode by its raw value. Since DEV-1562 it is the
	/// look's mode, and setting it keeps whether the look is transparent.
	@Test
	internal func automationReadsAndSetsTheModeAsAChoice() async throws {
		#expect(AutomationPreferenceKey.darkPages.schema == .choice(["off", "withTheme", "always"]))
		var preferences: BrowserPreferences = .init()
		preferences.pageLookPreference.choose(.original)
		#expect(AutomationPreferenceKey.darkPages.value(in: preferences) == .string("off"))

		preferences = try preferences.applying([.init(key: .darkPages, value: .string("withTheme"))])
		#expect(preferences.darkPages == .withTheme)
		#expect(preferences.pageLook == .system)
		#expect(AutomationPreferenceKey.darkPages.value(in: preferences) == .string("withTheme"))

		// The mode a look already has leaves the look alone: Light stays Light for "off".
		preferences.pageLookPreference.choose(.light)
		preferences = try preferences.applying([.init(key: .darkPages, value: .string("off"))])
		#expect(preferences.pageLook == .light)

		preferences.pageLookPreference.choose(.transparent)
		preferences = try preferences.applying([.init(key: .darkPages, value: .string("always"))])
		#expect(preferences.pageLook == .transparentDark)

		for invalid: AutomationPreferenceValue in [.string("sepia"), .string("Always"), .bool(true)] {
			#expect(throws: AutomationFailure.invalidValue) {
				try preferences.applying([.init(key: .darkPages, value: invalid)])
			}
		}
		#expect(!AutomationPreferenceKey.darkPages.isAppearance)
	}

	/// DEV-1562: agents read and set the look by its raw value.
	@Test
	internal func automationReadsAndSetsTheLookAsAChoice() async throws {
		#expect(
			AutomationPreferenceKey.pageLook.schema
				== .choice(["original", "dark", "light", "system", "transparent", "transparentDark", "transparentLight"])
		)
		var preferences: BrowserPreferences = .init()
		preferences = try preferences.applying([.init(key: .pageLook, value: .string("transparentLight"))])
		#expect(preferences.pageLook == .transparentLight)
		#expect(preferences.darkPages == .off)
		#expect(preferences.transparentPagesByDefault)
		#expect(AutomationPreferenceKey.pageLook.value(in: preferences) == .string("transparentLight"))
		#expect(AutomationPreferenceKey.darkPages.value(in: preferences) == .string("off"))

		for invalid: AutomationPreferenceValue in [.string("sepia"), .string("Dark"), .bool(true)] {
			#expect(throws: AutomationFailure.invalidValue) {
				try preferences.applying([.init(key: .pageLook, value: invalid)])
			}
		}
		#expect(!AutomationPreferenceKey.pageLook.isAppearance)
	}

	@Test
	internal func theFeatureFlagReadsTheEnvironmentThenDefaults() async throws {
		let suite: String = "DarkPagesTests-\(UUID().uuidString)"
		let defaults: UserDefaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }

		// On by default (DEV-1143).
		#expect(DarkPagesFeatureFlag.isEnabled(environment: [:], defaults: defaults))
		#expect(!DarkPagesFeatureFlag.isEnabled(environment: ["ARX_DARK_PAGES": "0"], defaults: defaults))
		defaults.set("off", forKey: "ARX_DARK_PAGES")
		#expect(!DarkPagesFeatureFlag.isEnabled(environment: [:], defaults: defaults))
		#expect(DarkPagesFeatureFlag.isEnabled(environment: ["ARX_DARK_PAGES": "1"], defaults: defaults))
	}
}
