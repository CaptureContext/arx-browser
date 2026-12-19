import BrowserCore
import Foundation
import Testing

/// DEV-1562: the page looks, what each is to an older Arx, and how every older value reads.
internal struct SitePageLookTests {
	// MARK: - The looks

	@Test
	internal func eachLookHasItsToneAndTransparency() async throws {
		let expected: [SitePageLook: (dark: PageTone, light: PageTone, transparent: Bool)] = [
			.original: (.original, .original, false),
			.dark: (.dark, .dark, false),
			.light: (.light, .light, false),
			.system: (.dark, .light, false),
			.transparent: (.dark, .light, true),
			.transparentDark: (.dark, .dark, true),
			.transparentLight: (.light, .light, true),
		]
		#expect(Set(expected.keys) == Set(SitePageLook.allCases))
		for (look, values) in expected {
			#expect(look.tone(appearanceIsDark: true) == values.dark, "\(look)")
			#expect(look.tone(appearanceIsDark: false) == values.light, "\(look)")
			#expect(look.isTransparent == values.transparent, "\(look)")
		}
	}

	@Test
	internal func theMenusListOnlyWhatThisArxCanShow() async throws {
		#expect(SitePageLook.offered(.all) == [.original, .dark, .light, .system, .transparent, .transparentDark, .transparentLight])

		// Transparent pages off: no transparent look.
		#expect(SitePageLook.offered(.init(darkPages: true, lightPages: true)) == [.original, .dark, .light, .system])

		// An engine that darkens but can't lighten: no Light.
		#expect(
			SitePageLook.offered(.init(darkPages: true, transparentPages: true))
				== [.original, .dark, .system, .transparent, .transparentDark]
		)

		// No dark pages: as the site draws itself, opaque or transparent.
		#expect(SitePageLook.offered(.init(transparentPages: true)) == [.original, .transparent])
		#expect(SitePageLook.offered(.init()) == [.original])
	}

	/// Turning transparent pages off keeps a transparent choice, and shows its opaque look.
	@Test
	internal func aTransparentLookFallsBackToItsOpaqueOneAndComesBack() async throws {
		let opaque: PageLookAvailability = .init(darkPages: true, lightPages: true)
		#expect(SitePageLook.transparent.available(opaque) == .system)
		#expect(SitePageLook.transparentDark.available(opaque) == .dark)
		#expect(SitePageLook.transparentLight.available(opaque) == .light)
		for look in SitePageLook.allCases {
			#expect(look.available(.all) == look)
			#expect(look.available(opaque) == look.opaque)
			#expect(!look.available(opaque).isTransparent)
		}

		// The stored look is what comes back.
		var preference: PageLookPreference = .look(.transparentDark)
		#expect(preference.chosen(transparentPagesAvailable: false) == .transparentDark)
		#expect(preference.chosen(transparentPagesAvailable: false).available(opaque) == .dark)
		#expect(preference.chosen(transparentPagesAvailable: true).available(.all) == .transparentDark)

		// Choosing another look while they are off replaces it.
		preference.choose(.light)
		#expect(preference.chosen(transparentPagesAvailable: true) == .light)
	}

	@Test
	internal func aLookThisArxCannotToneFallsBackToOriginal() async throws {
		let darkening: PageLookAvailability = .init(darkPages: true, transparentPages: true)
		#expect(SitePageLook.light.available(darkening) == .original)
		#expect(SitePageLook.transparentLight.available(darkening) == .transparent)
		#expect(SitePageLook.system.available(darkening) == .system)

		// System without lightening is what Dark pages' With the theme was: dark with dark
		// windows, the site as it draws itself with light ones.
		#expect(SitePageLook.system.tone(appearanceIsDark: true, availability: darkening) == .dark)
		#expect(SitePageLook.system.tone(appearanceIsDark: false, availability: darkening) == .original)
		#expect(SitePageLook.transparent.tone(appearanceIsDark: false, availability: darkening) == .original)
		#expect(SitePageLook.system.tone(appearanceIsDark: false, availability: .all) == .light)

		let plain: PageLookAvailability = .init(transparentPages: true)
		#expect(SitePageLook.dark.available(plain) == .original)
		#expect(SitePageLook.system.available(plain) == .original)
		#expect(SitePageLook.transparentDark.available(plain) == .transparent)
		#expect(SitePageLook.transparent.tone(appearanceIsDark: true, availability: plain) == .original)
	}

	// MARK: - Older values

	/// Every value Arx 0.5.0 stored: Dark pages' mode alone.
	@Test
	internal func everyModeOfArx05ReadsAsTheLookThatTonesTheSame() async throws {
		let looks: [DarkPagesMode: SitePageLook] = [.off: .original, .withTheme: .system, .always: .dark]
		#expect(Set(looks.keys) == Set(DarkPagesMode.allCases))
		let engine: PageLookAvailability = .init(darkPages: true)
		for (mode, look) in looks {
			// 0.5.0 had no transparent pages, so the flag changes nothing for its files.
			let preference: PageLookPreference = .init(darkPages: mode, transparentByDefault: true)
			#expect(preference.chosen(transparentPagesAvailable: false) == look, "\(mode)")
			#expect(look.darkPagesMode == mode, "\(mode)")

			// No site changes: the look darkens exactly when the mode did, on the engine 0.5.0 has.
			for isDark in [true, false] {
				let tone = look.tone(appearanceIsDark: isDark, availability: engine)
				#expect((tone == .dark) == mode.isActive(appearanceIsDark: isDark), "\(mode) dark: \(isDark)")
				#expect(tone != .light, "\(mode) dark: \(isDark)")
			}
		}
	}

	/// Every value the builds between 0.5.0 and 0.6.0 stored: the mode, and whether sites were
	/// transparent by default, which counted only while transparent pages were on.
	@Test
	internal func everyWebsiteAppearanceReadsAsItsLook() async throws {
		let looks: [(DarkPagesMode, Bool, SitePageLook)] = [
			(.off, false, .original),
			(.withTheme, false, .system),
			(.always, false, .dark),
			(.off, true, .transparent),
			(.withTheme, true, .transparent),
			(.always, true, .transparentDark),
		]
		for (mode, transparent, look) in looks {
			let preference: PageLookPreference = .init(darkPages: mode, transparentByDefault: transparent)
			#expect(preference.chosen(transparentPagesAvailable: true) == look, "\(mode) \(transparent)")
			#expect(look.isTransparent == transparent, "\(mode) \(transparent)")

			// With transparent pages off the default was never transparent.
			#expect(!preference.chosen(transparentPagesAvailable: false).isTransparent, "\(mode) \(transparent)")
		}
	}

	/// What a Mac on 0.5.0 makes of each look: the mode that darkens as nearly as it can.
	@Test
	internal func everyLookHasAModeForArx05() async throws {
		let modes: [SitePageLook: DarkPagesMode] = [
			.original: .off,
			.dark: .always,
			.light: .off,
			.system: .withTheme,
			.transparent: .withTheme,
			.transparentDark: .always,
			.transparentLight: .off,
		]
		#expect(Set(modes.keys) == Set(SitePageLook.allCases))
		for (look, mode) in modes {
			#expect(look.darkPagesMode == mode, "\(look)")
			let preference: PageLookPreference = .look(look)
			#expect(preference.darkPages == mode, "\(look)")
			#expect(preference.transparentByDefault == look.isTransparent, "\(look)")
			#expect(preference.chosen(transparentPagesAvailable: true) == look, "\(look)")
			#expect(preference.chosen(transparentPagesAvailable: false) == look, "\(look)")
		}
	}

	@Test
	internal func aModeChangedByArx05WinsOverAnOlderLook() async throws {
		// This Mac chose Light; a Mac on 0.5.0 then chose Always. The look no longer agrees.
		var preference: PageLookPreference = .look(.light)
		preference.darkPages = .always
		#expect(preference.chosen(transparentPagesAvailable: false) == .dark)

		// Transparent by default still says what the look was, while transparent pages are on.
		preference = .look(.transparentLight)
		preference.darkPages = .always
		#expect(preference.chosen(transparentPagesAvailable: true) == .transparentDark)
		#expect(preference.chosen(transparentPagesAvailable: false) == .dark)
	}

	@Test
	internal func aLookDroppedByArx05IsKeptOnThisMac() async throws {
		// A Mac on 0.5.0 saved its Appearance settings: the synced look is gone, the mode stands.
		var preference: PageLookPreference = .look(.light)
		preference.look = nil
		#expect(preference.chosen(transparentPagesAvailable: false) == .light)

		// Another Mac on 0.6.0 chose since: its look is the newer one.
		preference.look = .original
		#expect(preference.chosen(transparentPagesAvailable: false) == .original)
	}

	// MARK: - Preferences files

	private func preferences(_ fields: [String: Any]) throws -> BrowserPreferences {
		var object: [String: Any] = try #require(
			try JSONSerialization.jsonObject(with: JSONEncoder().encode(BrowserPreferences())) as? [String: Any]
		)
		for key in ["darkPages", "pageLook", "pageLookOnThisMac", "transparentPagesByDefault"] {
			object.removeValue(forKey: key)
		}
		object.merge(fields) { _, new in new }
		return try JSONDecoder().decode(BrowserPreferences.self, from: JSONSerialization.data(withJSONObject: object))
	}

	@Test
	internal func aFileFromArx05ReadsItsMode() async throws {
		for (mode, look) in [("off", SitePageLook.original), ("withTheme", .system), ("always", .dark)] {
			let read = try preferences(["darkPages": mode])
			#expect(read.pageLook == nil)
			#expect(read.pageLookPreference.chosen(transparentPagesAvailable: false) == look, "\(mode)")
		}

		// No mode at all, as before DEV-1020: off.
		#expect(try preferences([:]).pageLookPreference.chosen(transparentPagesAvailable: false) == .original)
	}

	@Test
	internal func aFileFromBefore06ReadsItsWebsiteAppearance() async throws {
		let read = try preferences(["darkPages": "always", "transparentPagesByDefault": true])
		#expect(read.pageLookPreference.chosen(transparentPagesAvailable: true) == .transparentDark)

		let opaque = try preferences(["darkPages": "withTheme", "transparentPagesByDefault": false])
		#expect(opaque.pageLookPreference.chosen(transparentPagesAvailable: true) == .system)
	}

	@Test
	internal func aChosenLookSurvivesSavingAndWritesItsMode() async throws {
		for look in SitePageLook.allCases {
			var preferences: BrowserPreferences = .init()
			preferences.pageLookPreference.choose(look)
			let saved: Data = try JSONEncoder().encode(preferences)
			let object: [String: Any] = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
			#expect(object["darkPages"] as? String == look.darkPagesMode.rawValue, "\(look)")
			#expect(object["pageLook"] as? String == look.rawValue, "\(look)")

			let read = try JSONDecoder().decode(BrowserPreferences.self, from: saved)
			#expect(read.pageLookPreference.chosen(transparentPagesAvailable: false) == look, "\(look)")
			#expect(read.general.pageLook == preferences.general.pageLook, "\(look)")
		}
	}

	@Test
	internal func aFileReadsALookFromANewerArxAsItsMode() async throws {
		let read = try preferences(["darkPages": "always", "pageLook": "sepia", "pageLookOnThisMac": "sepia"])
		#expect(read.pageLook == nil)
		#expect(read.pageLookOnThisMac == nil)
		#expect(read.pageLookPreference.chosen(transparentPagesAvailable: false) == .dark)
	}

	/// Reading keeps the synced look on this Mac, so a later save by a Mac on 0.5.0 can't
	/// bring an older one back.
	@Test
	internal func readingKeepsTheSyncedLookOnThisMac() async throws {
		let read = try preferences(["darkPages": "off", "pageLook": "original", "pageLookOnThisMac": "light"])
		#expect(read.pageLookOnThisMac == .original)

		// A synced look the mode has moved away from is older than the mode: this Mac's stays.
		let stale = try preferences(["darkPages": "off", "pageLook": "dark", "pageLookOnThisMac": "light"])
		#expect(stale.pageLookOnThisMac == .light)
		#expect(stale.pageLookPreference.chosen(transparentPagesAvailable: false) == .light)
	}

	// MARK: - Site looks

	/// A site Arx 0.5.0 turned dark pages off for, and one an older build set to Light, is
	/// Original: the same list, the same meaning, whatever the default.
	@Test
	internal func aDarkPagesOffSiteIsOriginalUnderEveryDefault() async throws {
		let profile: Profile = .init(id: .init(rawValue: UUID()), name: "Work", darkPagesOffSites: ["figma.com"])
		let url: URL = try #require(URL(string: "https://www.figma.com/file"))
		for look in SitePageLook.allCases {
			for isDark in [true, false] {
				let configuration: DarkPagesConfiguration = .init(
					look: look, appearanceIsDark: isDark, profiles: [profile],
					siteLooks: [profile.id: ["figma.com": .transparentDark]]
				)
				#expect(configuration.tone(of: url, in: profile.id) == .original, "\(look)")
				#expect(configuration.opaqueSites(for: profile.id) == ["figma.com"], "\(look)")
				#expect(configuration.transparentSites(for: profile.id).isEmpty, "\(look)")
			}
		}
	}

	/// The site looks older builds stored, Dark and Transparent, tone as they did on the engine
	/// those builds have.
	@Test
	internal func olderSiteLooksToneAsTheyDid() async throws {
		let profile: Profile = .init(id: .init(rawValue: UUID()), name: "Work")
		let looks: [Profile.ID: [String: SitePageLook]] = [profile.id: ["railway.com": .dark, "linear.app": .transparent]]
		let engine: PageLookAvailability = .init(darkPages: true, transparentPages: true)
		let railway: URL = try #require(URL(string: "https://railway.com"))
		let linear: URL = try #require(URL(string: "https://linear.app"))
		for look in [SitePageLook.original, .system, .dark] {
			for isDark in [true, false] {
				let configuration: DarkPagesConfiguration = .init(
					look: look, appearanceIsDark: isDark, profiles: [profile], siteLooks: looks, availability: engine
				)

				// Dark was dark whatever the windows; Transparent was dark with dark windows only.
				#expect(configuration.tone(of: railway, in: profile.id) == .dark, "\(look) \(isDark)")
				#expect(configuration.tone(of: linear, in: profile.id) == (isDark ? .dark : .original), "\(look) \(isDark)")
				#expect(configuration.opaqueSites(for: profile.id) == ["railway.com"], "\(look) \(isDark)")
				#expect(configuration.transparentSites(for: profile.id) == ["linear.app"], "\(look) \(isDark)")
			}
		}
	}

	@Test
	internal func siteLooksFollowWhatThisArxCanShow() async throws {
		let profile: Profile = .init(id: .init(rawValue: UUID()), name: "Work")
		let looks: [Profile.ID: [String: SitePageLook]] = [
			profile.id: ["a.example": .transparentDark, "b.example": .light, "c.example": .transparentLight, "d.example": .system],
		]

		// Transparent pages off: the transparent looks are their opaque ones.
		let opaque: DarkPagesConfiguration = .init(
			look: .transparent, appearanceIsDark: false, profiles: [profile], siteLooks: looks,
			availability: .init(darkPages: true, lightPages: true)
		)
		#expect(!opaque.transparentByDefault)
		#expect(opaque.lightensByDefault)
		#expect(opaque.transparentSites(for: profile.id).isEmpty)
		#expect(opaque.onSites(for: profile.id) == ["a.example"])
		#expect(opaque.lightSites(for: profile.id) == ["b.example", "c.example", "d.example"])
		#expect(Set(opaque.opaqueSites(for: profile.id)) == ["a.example", "b.example", "c.example", "d.example"])

		// An engine that can't lighten: Light is Original, Transparent Light is Transparent.
		let darkening: DarkPagesConfiguration = .init(
			look: .original, appearanceIsDark: true, profiles: [profile], siteLooks: looks,
			availability: .init(darkPages: true, transparentPages: true)
		)
		#expect(darkening.lightSites(for: profile.id).isEmpty)
		#expect(darkening.offSites(for: profile.id) == ["b.example"])
		#expect(darkening.onSites(for: profile.id) == ["a.example", "c.example", "d.example"])
		#expect(darkening.transparentSites(for: profile.id) == ["a.example", "c.example"])
	}

	// MARK: - Already dark, already light

	@Test
	internal func aPageAlreadyInItsToneIsLeftAlone() async throws {
		#expect(PageTone.dark.treatment(drawn: .dark) == .keepDark)
		#expect(PageTone.dark.treatment(drawn: .light) == .darken)
		#expect(PageTone.light.treatment(drawn: .light) == .keepLight)
		#expect(PageTone.light.treatment(drawn: .dark) == .lighten)
		for drawn: DrawnTone? in [.dark, .light, nil] {
			#expect(PageTone.original.treatment(drawn: drawn) == .original)
		}

		// Unmeasured: Dark darkens, so a light site never flashes white; Light waits.
		#expect(PageTone.dark.treatment(drawn: nil) == .darken)
		#expect(PageTone.light.treatment(drawn: nil) == .keepLight)
	}

	@Test
	internal func aDrawnToneSettlesAndDoesNotFlipOnMixedReadings() async throws {
		var tracker: DrawnToneTracker = .init()
		var changes: [Bool] = []
		changes.append(tracker.read(.init(dark: 0.4, light: 0.5)))
		#expect(tracker.tone == nil)

		changes.append(tracker.read(.init(dark: 0.9, light: 0.05)))
		#expect(tracker.tone == .dark)

		// Halfway through a late theme, or a page of mixed panels: nothing changes.
		changes.append(tracker.read(.init(dark: 0.45, light: 0.55)))
		changes.append(tracker.read(.init(dark: 0.3, light: 0.3)))
		#expect(tracker.tone == .dark)

		// The theme arrived.
		changes.append(tracker.read(.init(dark: 0.1, light: 0.85)))
		#expect(tracker.tone == .light)
		changes.append(tracker.read(.init(dark: 0.1, light: 0.85)))
		changes.append(tracker.read(.init(dark: 0.55, light: 0.45)))
		#expect(tracker.tone == .light)
		#expect(changes == [false, true, false, false, true, false, false])
	}
}
