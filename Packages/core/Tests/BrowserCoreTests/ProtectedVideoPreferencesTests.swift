import BrowserCore
import Foundation
import Testing

/// DEV-1519: how protected video plays, per profile and per site.
internal struct ProtectedVideoPreferencesTests {
	private let work = Profile.ID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
	private let home = Profile.ID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
	private let netflix = URL(string: "https://www.netflix.com/watch/1")!
	private let example = URL(string: "https://video.example.com/watch")!

	@Test
	internal func withoutWidevineEverythingPlaysInWebKit() async throws {
		var preferences = ProtectedVideoPreferences(mode: .ask)
		preferences.remember(.widevine, for: netflix, profile: work)
		#expect(preferences.decision(for: netflix, profile: work, widevine: false) == .play(.webKit))
		#expect(preferences.effectiveMode(widevine: false) == .webKit)
		#expect(!preferences.keepsInChromium(netflix, profile: work, widevine: false))
	}

	@Test
	internal func theModeDecidesUnlessASiteWasRemembered() async throws {
		var preferences = ProtectedVideoPreferences()
		#expect(preferences.decision(for: example, profile: work, widevine: true) == .play(.webKit))
		preferences.mode = .widevine
		#expect(preferences.decision(for: example, profile: work, widevine: true) == .play(.widevine))
		preferences.mode = .ask
		#expect(preferences.decision(for: example, profile: work, widevine: true) == .ask)

		preferences.remember(.webKit, for: example, profile: work)
		#expect(preferences.decision(for: example, profile: work, widevine: true) == .play(.webKit))
		#expect(preferences.decision(for: URL(string: "https://example.com")!, profile: work, widevine: true) == .ask)
	}

	/// Profiles are sandboxes: a choice made in one is never used in another.
	@Test
	internal func choicesStayInTheirProfile() async throws {
		var preferences = ProtectedVideoPreferences(mode: .ask)
		preferences.remember(.widevine, for: netflix, profile: work)
		#expect(preferences[work].sites == ["netflix.com": .widevine])
		#expect(preferences.decision(for: netflix, profile: work, widevine: true) == .play(.widevine))
		#expect(preferences.decision(for: netflix, profile: home, widevine: true) == .ask)
	}

	/// A site covers its subdomains, and the longest remembered site wins.
	@Test
	internal func theLongestRememberedSiteWins() async throws {
		var preferences = ProtectedVideoPreferences(mode: .ask)
		preferences.remember(.webKit, for: URL(string: "https://example.com")!, profile: work)
		preferences.remember(.widevine, for: example, profile: work)
		#expect(preferences[work].sites == ["example.com": .webKit, "video.example.com": .widevine])
		#expect(preferences.decision(for: example, profile: work, widevine: true) == .play(.widevine))
		#expect(
			preferences.decision(for: URL(string: "https://shop.example.com")!, profile: work, widevine: true)
				== .play(.webKit)
		)
		#expect(preferences[work].sorted.map(\.site) == ["example.com", "video.example.com"])
	}

	@Test
	internal func onlySecurePagesAreRemembered() async throws {
		var preferences = ProtectedVideoPreferences(mode: .ask)
		preferences.remember(.widevine, for: URL(string: "http://example.com")!, profile: work)
		#expect(preferences[work].isEmpty)
		#expect(preferences.profiles.isEmpty)
	}

	@Test
	internal func forgettingTheLastSiteDropsTheProfile() async throws {
		var preferences = ProtectedVideoPreferences(mode: .ask)
		preferences.remember(.widevine, for: netflix, profile: work)
		preferences.forget(site: "netflix.com", profile: work)
		#expect(preferences.profiles.isEmpty)
		#expect(preferences.decision(for: netflix, profile: work, widevine: true) == .ask)
	}

	/// Built-in streaming sites stay in Chromium when Widevine may play them; a site the person
	/// listed keeps moving to WebKit unless they chose Widevine for it.
	@Test
	internal func streamingSitesStayInChromiumOnlyWhenWidevineMayPlayThem() async throws {
		var preferences = ProtectedVideoPreferences()
		#expect(!preferences.keepsInChromium(netflix, profile: work, widevine: true))
		preferences.mode = .widevine
		#expect(preferences.keepsInChromium(netflix, profile: work, widevine: true))
		preferences.mode = .ask
		#expect(preferences.keepsInChromium(netflix, profile: work, widevine: true))
		#expect(!preferences.keepsInChromium(example, profile: work, widevine: true))

		preferences.remember(.webKit, for: netflix, profile: work)
		#expect(!preferences.keepsInChromium(netflix, profile: work, widevine: true))
		preferences.remember(.widevine, for: example, profile: work)
		#expect(preferences.keepsInChromium(example, profile: work, widevine: true))
	}

	/// The engine downloads Google's CDM only when something may use it.
	@Test
	internal func widevineIsUsedByItsModeOrARememberedSite() async throws {
		var preferences = ProtectedVideoPreferences()
		#expect(!preferences.usesWidevine)
		preferences.mode = .ask
		#expect(!preferences.usesWidevine)
		preferences.remember(.webKit, for: netflix, profile: work)
		#expect(!preferences.usesWidevine)
		preferences.remember(.widevine, for: example, profile: home)
		#expect(preferences.usesWidevine)
		preferences = .init(mode: .widevine)
		#expect(preferences.usesWidevine)
	}

	@Test
	internal func decodingFallsBackToWebKit() async throws {
		let json = Data(#"{"mode":"someday","profiles":{}}"#.utf8)
		let decoded = try JSONDecoder().decode(ProtectedVideoPreferences.self, from: json)
		#expect(decoded == .init())

		var preferences = ProtectedVideoPreferences(mode: .ask)
		preferences.remember(.widevine, for: netflix, profile: work)
		let roundTrip = try JSONDecoder().decode(
			ProtectedVideoPreferences.self,
			from: JSONEncoder().encode(preferences)
		)
		#expect(roundTrip == preferences)

		let old = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(BrowserPreferences()))
		#expect(old.protectedVideo == .init())
	}

	@Test
	internal func theFlagIsOffByDefault() async throws {
		let defaults = UserDefaults(suiteName: "ProtectedVideoPreferencesTests.\(UUID())")!
		#expect(FeatureFlag.offByDefault.contains(.widevine))
		#expect(!FeatureFlag.widevine.isOn(environment: [:], defaults: defaults))
		#expect(FeatureFlag.widevine.isOn(environment: ["ARX_WIDEVINE": "1"], defaults: defaults))
	}
}
