import BrowserCore
import Foundation
import Testing

/// DEV-1562: the page looks and Transparency, what each is to an older Arx, and how every older
/// value reads.
internal struct SitePageLookTests {
	// MARK: - The looks

	@Test
	internal func eachLookHasItsTone() async throws {
		let expected: [SitePageLook: (dark: PageTone, light: PageTone)] = [
			.original: (.original, .original),
			.dark: (.dark, .dark),
			.light: (.light, .light),
			.system: (.dark, .light),
		]
		#expect(Set(expected.keys) == Set(SitePageLook.allCases))
		for (look, values) in expected {
			#expect(look.tone(appearanceIsDark: true) == values.dark, "\(look)")
			#expect(look.tone(appearanceIsDark: false) == values.light, "\(look)")
		}
	}

	/// Transparent pages add no look: Transparency is a setting of its own.
	@Test
	internal func theMenusListOnlyWhatThisArxCanShow() async throws {
		#expect(SitePageLook.offered(.all) == [.original, .dark, .light, .system])
		#expect(SitePageLook.offered(.init(darkPages: true, lightPages: true)) == [.original, .dark, .light, .system])

		// An engine that darkens but can't lighten: no Light.
		#expect(SitePageLook.offered(.init(darkPages: true, transparentPages: true)) == [.original, .dark, .system])

		// No dark pages: as the site draws itself.
		#expect(SitePageLook.offered(.init(transparentPages: true)) == [.original])
		#expect(SitePageLook.offered(.init()) == [.original])
	}

	@Test
	internal func aLookThisArxCannotToneFallsBackToOriginal() async throws {
		let darkening: PageLookAvailability = .init(darkPages: true, transparentPages: true)
		#expect(SitePageLook.light.available(darkening) == .original)
		#expect(SitePageLook.system.available(darkening) == .system)
		for look in SitePageLook.allCases {
			#expect(look.available(.all) == look)
		}

		// System without lightening is what Dark pages' With the theme was: dark with dark
		// windows, the site as it draws itself with light ones.
		#expect(SitePageLook.system.tone(appearanceIsDark: true, availability: darkening) == .dark)
		#expect(SitePageLook.system.tone(appearanceIsDark: false, availability: darkening) == .original)
		#expect(SitePageLook.system.tone(appearanceIsDark: false, availability: .all) == .light)

		let plain: PageLookAvailability = .init(transparentPages: true)
		#expect(SitePageLook.dark.available(plain) == .original)
		#expect(SitePageLook.system.available(plain) == .original)
		#expect(SitePageLook.dark.tone(appearanceIsDark: true, availability: plain) == .original)

		// The stored look is what comes back.
		let preference: PageLookPreference = .look(.light)
		#expect(preference.chosen == .light)
		#expect(preference.chosen.available(darkening) == .original)
		#expect(preference.chosen.available(.all) == .light)
	}

	// MARK: - Older values

	/// Every value Arx 0.5.0 stored: Dark pages' mode alone.
	@Test
	internal func everyModeOfArx05ReadsAsTheLookThatTonesTheSame() async throws {
		let looks: [DarkPagesMode: SitePageLook] = [.off: .original, .withTheme: .system, .always: .dark]
		#expect(Set(looks.keys) == Set(DarkPagesMode.allCases))
		let engine: PageLookAvailability = .init(darkPages: true)
		for (mode, look) in looks {
			let preference: PageLookPreference = .init(darkPages: mode)
			#expect(preference.chosen == look, "\(mode)")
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
	/// transparent by default. Each reads as the look and the Transparency that tone and fade a
	/// site as that pair did.
	@Test
	internal func everyWebsiteAppearanceReadsAsItsLookAndTransparency() async throws {
		let profile: Profile = .init(id: .init(rawValue: UUID()), name: "Work")
		let url: URL = try #require(URL(string: "https://news.example"))
		let engine: PageLookAvailability = .init(darkPages: true, transparentPages: true)
		for mode in DarkPagesMode.allCases {
			for transparent in [true, false] {
				let read = try preferences(["darkPages": mode.rawValue, "transparentPagesByDefault": transparent])
				#expect(read.pageLookPreference.chosen == .init(darkPages: mode), "\(mode) \(transparent)")
				#expect(read.transparentPagesByDefault == transparent, "\(mode) \(transparent)")

				for isDark in [true, false] {
					let configuration: DarkPagesConfiguration = .init(
						look: read.pageLookPreference.chosen,
						transparentByDefault: read.transparentPagesByDefault,
						appearanceIsDark: isDark,
						profiles: [profile],
						availability: engine
					)
					#expect(configuration.darkens(url, in: profile.id) == mode.isActive(appearanceIsDark: isDark))
					#expect(configuration.transparentByDefault == transparent)
				}
			}
		}

		// Transparent websites is off by default since 20 Dec 2026: a file without it, from 0.5.0
		// or a fresh install, reads Off, a saved On stays On, and so does a new set of preferences.
		#expect(try !preferences(["darkPages": "always"]).transparentPagesByDefault)
		#expect(try preferences(["darkPages": "always", "transparentPagesByDefault": true]).transparentPagesByDefault)
		#expect(!BrowserPreferences().transparentPagesByDefault)
		#expect(!BrowserPreferences().general.transparentPagesByDefault)

		// The blur's switch is gone: a saved one is read past and not written back.
		let blurred = try preferences(["transparentPageBlur": true, "transparentPagesByDefault": true])
		#expect(blurred.transparentPagesByDefault)
		let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(blurred)) as? [String: Any]
		#expect(written?["transparentPageBlur"] == nil)
	}

	/// What a Mac on 0.5.0 makes of each look: the mode that darkens as nearly as it can.
	@Test
	internal func everyLookHasAModeForArx05() async throws {
		let modes: [SitePageLook: DarkPagesMode] = [
			.original: .off,
			.dark: .always,
			.light: .off,
			.system: .withTheme,
		]
		#expect(Set(modes.keys) == Set(SitePageLook.allCases))
		for (look, mode) in modes {
			#expect(look.darkPagesMode == mode, "\(look)")
			let preference: PageLookPreference = .look(look)
			#expect(preference.darkPages == mode, "\(look)")
			#expect(preference.chosen == look, "\(look)")
		}
	}

	@Test
	internal func aModeChangedByArx05WinsOverAnOlderLook() async throws {
		// This Mac chose Light; a Mac on 0.5.0 then chose Always. The look no longer agrees.
		var preference: PageLookPreference = .look(.light)
		preference.darkPages = .always
		#expect(preference.chosen == .dark)
	}

	@Test
	internal func aLookDroppedByArx05IsKeptOnThisMac() async throws {
		// A Mac on 0.5.0 saved its Appearance settings: the synced look is gone, the mode stands.
		var preference: PageLookPreference = .look(.light)
		preference.look = nil
		#expect(preference.chosen == .light)

		// Another Mac on 0.6.0 chose since: its look is the newer one.
		preference.look = .original
		#expect(preference.chosen == .original)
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
			#expect(read.pageLookPreference.chosen == look, "\(mode)")
		}

		// No mode at all, as before DEV-1020: off.
		#expect(try preferences([:]).pageLookPreference.chosen == .original)
	}

	@Test
	internal func aChosenLookSurvivesSavingAndWritesItsMode() async throws {
		for look in SitePageLook.allCases {
			var preferences: BrowserPreferences = .init()
			preferences.pageLookPreference.choose(look)
			preferences.transparentPagesByDefault = false
			let saved: Data = try JSONEncoder().encode(preferences)
			let object: [String: Any] = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
			#expect(object["darkPages"] as? String == look.darkPagesMode.rawValue, "\(look)")
			#expect(object["pageLook"] as? String == look.rawValue, "\(look)")

			let read = try JSONDecoder().decode(BrowserPreferences.self, from: saved)
			#expect(read.pageLookPreference.chosen == look, "\(look)")
			#expect(read.general.pageLook == preferences.general.pageLook, "\(look)")

			// Choosing a look leaves Transparency as it was: they are separate settings.
			#expect(!read.transparentPagesByDefault, "\(look)")
			#expect(!read.general.transparentPagesByDefault, "\(look)")
		}
	}

	/// A look this build doesn't know reads as the mode: one from a newer Arx, and the
	/// transparent looks the builds on the way to 0.6.0 wrote for a day.
	@Test
	internal func aFileReadsALookThisArxDoesNotKnowAsItsMode() async throws {
		for unknown in ["sepia", "transparent", "transparentDark", "transparentLight"] {
			let read = try preferences(["darkPages": "always", "pageLook": unknown, "pageLookOnThisMac": unknown])
			#expect(read.pageLook == nil, "\(unknown)")
			#expect(read.pageLookOnThisMac == nil, "\(unknown)")
			#expect(read.pageLookPreference.chosen == .dark, "\(unknown)")
		}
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
		#expect(stale.pageLookPreference.chosen == .light)
	}

	// MARK: - Site looks and Transparency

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
					siteLooks: [profile.id: ["figma.com": .dark]]
				)
				#expect(configuration.tone(of: url, in: profile.id) == .original, "\(look)")
			}
		}
	}

	/// A site's look and its Transparency don't touch each other: every pair gives the look's
	/// tone and the Transparency's list.
	@Test
	internal func aSitesLookAndTransparencyAreIndependent() async throws {
		let profile: Profile = .init(id: .init(rawValue: UUID()), name: "Work", darkPagesOffSites: ["original.example"])
		let looks: [Profile.ID: [String: SitePageLook]] = [
			profile.id: ["dark.example": .dark, "light.example": .light, "system.example": .system],
		]
		let sites = ["original.example", "dark.example", "light.example", "system.example", "default.example"]
		for transparency: SitePageTransparency? in [.on, .off, nil] {
			for byDefault in [true, false] {
				let stored: [Profile.ID: [String: SitePageTransparency]] =
					transparency.map { value in [profile.id: Dictionary(uniqueKeysWithValues: sites.map { ($0, value) })] } ?? [:]
				let configuration: DarkPagesConfiguration = .init(
					look: .original,
					transparentByDefault: byDefault,
					appearanceIsDark: true,
					profiles: [profile],
					siteLooks: looks,
					siteTransparency: stored
				)
				let tone = { (site: String) in configuration.tone(of: URL(string: "https://\(site)")!, in: profile.id) }
				#expect(tone("original.example") == .original)
				#expect(tone("dark.example") == .dark)
				#expect(tone("light.example") == .light)
				#expect(tone("system.example") == .dark)
				#expect(tone("default.example") == .original)
				#expect(configuration.transparentByDefault == byDefault)
				#expect(configuration.opaqueSites(for: profile.id) == (transparency == .off ? sites.sorted() : []))

				// The transparent sites are listed only where the default leaves a site opaque.
				#expect(configuration.transparentSites(for: profile.id) == (transparency == .on && !byDefault ? sites.sorted() : []))
			}
		}
	}

	/// The site looks older builds stored, Dark and Transparent, as the pairs their Boosts read
	/// as (Dark with Transparency off, System with it on): toned and faded as they were, on the
	/// engine those builds have.
	@Test
	internal func olderSiteLooksToneAndFadeAsTheyDid() async throws {
		let profile: Profile = .init(id: .init(rawValue: UUID()), name: "Work")
		let looks: [Profile.ID: [String: SitePageLook]] = [profile.id: ["railway.com": .dark, "linear.app": .system]]
		let transparency: [Profile.ID: [String: SitePageTransparency]] = [profile.id: ["railway.com": .off, "linear.app": .on]]
		let engine: PageLookAvailability = .init(darkPages: true, transparentPages: true)
		let railway: URL = try #require(URL(string: "https://railway.com"))
		let linear: URL = try #require(URL(string: "https://linear.app"))
		for look in [SitePageLook.original, .system, .dark] {
			for isDark in [true, false] {
				let configuration: DarkPagesConfiguration = .init(
					look: look, transparentByDefault: false, appearanceIsDark: isDark, profiles: [profile],
					siteLooks: looks, siteTransparency: transparency, availability: engine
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
			profile.id: ["a.example": .dark, "b.example": .light, "d.example": .system],
		]

		let all: DarkPagesConfiguration = .init(look: .system, appearanceIsDark: false, profiles: [profile], siteLooks: looks)
		#expect(all.lightensByDefault)
		#expect(all.onSites(for: profile.id) == ["a.example"])
		#expect(all.lightSites(for: profile.id) == ["b.example", "d.example"])

		// An engine that can't lighten: Light is Original, and so is System in light windows.
		let darkening: DarkPagesConfiguration = .init(
			look: .system, appearanceIsDark: false, profiles: [profile], siteLooks: looks,
			availability: .init(darkPages: true, transparentPages: true)
		)
		#expect(!darkening.lightensByDefault)
		#expect(!darkening.isActive)
		#expect(darkening.lightSites(for: profile.id).isEmpty)
		#expect(darkening.offSites(for: profile.id) == ["b.example", "d.example"])
		#expect(darkening.onSites(for: profile.id) == ["a.example"])
	}

	/// Before DEV-1562 a site left as it draws itself was also kept opaque. The sites that were
	/// get a Transparency of Off, once; one that already has a Transparency keeps it.
	@Test
	internal func theSitesOpaqueBeforeTransparencyAreTheOriginalOnesWithoutOne() async throws {
		let work: Profile = .init(id: .init(rawValue: UUID()), name: "Work", darkPagesOffSites: ["figma.com", "linear.app"])
		let home: Profile = .init(id: .init(rawValue: UUID()), name: "Home")
		let sites = SitePageTransparency.sitesOpaqueBeforeTransparency(
			profiles: [work, home],
			stored: [work.id: ["linear.app": .on, "news.example": .off]]
		)
		#expect(sites == [work.id: ["figma.com"]])
	}

	// MARK: - Already dark, already light

	@Test
	internal func aPageAlreadyInItsToneIsLeftAlone() async throws {
		#expect(PageTone.dark.treatment(drawn: .dark) == .keepDark)
		#expect(PageTone.light.treatment(drawn: .light) == .keepLight)
		#expect(PageTone.light.treatment(drawn: .dark) == .lighten)
		for drawn: DrawnTone? in [.dark, .light, nil] {
			#expect(PageTone.original.treatment(drawn: drawn) == .original)
		}

		// Unmeasured: Dark darkens, so a light site never flashes white; Light waits.
		#expect(PageTone.dark.treatment(drawn: nil) == .darken)
		#expect(PageTone.light.treatment(drawn: nil) == .keepLight)
	}

	/// Gmail under Dark: an engine takes its two `prefers-color-scheme: dark` rules for a dark
	/// theme and leaves it alone, so it stayed light. Measured light, it is darkened over them.
	@Test
	internal func aPageMeasuredLightUnderDarkIsDarkenedWhateverDarkRulesItHas() async throws {
		#expect(PageTone.dark.treatment(drawn: .light) == .darkenDrawnLight)
		// That is another treatment than an unmeasured page's, so the engine is told.
		#expect(PageTone.dark.treatment(drawn: .light) != PageTone.dark.treatment(drawn: nil))
		// A reading that settles nothing leaves the tracker without a tone, and the page as it was.
		var tracker = DrawnToneTracker()
		tracker.read(.init(dark: 0.3, light: 0.5))
		#expect(PageTone.dark.treatment(drawn: tracker.tone) == .darken)
		tracker.read(.init(dark: 0.02, light: 0.9))
		#expect(PageTone.dark.treatment(drawn: tracker.tone) == .darkenDrawnLight)
		// A dark theme that arrives late is measured dark, and the page is then kept.
		tracker.read(.init(dark: 0.85, light: 0.05))
		#expect(PageTone.dark.treatment(drawn: tracker.tone) == .keepDark)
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
