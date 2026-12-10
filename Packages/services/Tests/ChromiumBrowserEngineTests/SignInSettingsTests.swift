import BrowserCore
import BrowserEngineClient
import ChromiumEngine
import Foundation
import Testing
@testable import ChromiumBrowserEngine

/// DEV-1492: what sign-in fields offer and where passkey requests go, app-wide and per profile.
@MainActor
internal struct SignInSettingsTests {
	private let work = Profile.ID(rawValue: UUID())
	private let home = Profile.ID(rawValue: UUID())

	@Test
	internal func eachAutofillChoiceKeepsItsRows() {
		// Grouping, ask-first and Arx's key are regular (Max, DEV-1487): every build. Auto puts saved
		// passwords below the rows above them and shows Arx's key where iCloud Passwords owns the field.
		#expect(AutofillSource.auto.engineSuggestions == [.passwords, .passkeys, .passwordsLast, .otherSourcesBelow, .keyButton])
		// "Always ask" offers what Auto does, grouped by source.
		#expect(AutofillSource.alwaysAsk.engineSuggestions == [.passwords, .passkeys, .sourcesFirst, .keyButton])
		#if APPLE_PASSWORDS_EXPERIMENT
		// Apple Passwords keeps every row of the engine's own out of sign-in fields.
		#expect(AutofillSource.applePasswords.engineSuggestions == [.providerOnly])
		#else
		#expect(AutofillSource.allCases == [.auto, .chromium, .iCloudPasswords, .passkeys, .alwaysAsk])
		#endif
		#expect(AutofillSource.chromium.engineSuggestions == [.passwords])
		// Only Arx's key, where the extension owns the field.
		#expect(AutofillSource.iCloudPasswords.engineSuggestions == [.keyButton])
		#expect(AutofillSource.passkeys.engineSuggestions == [.passkeys])
		#expect(AutofillSource.default == .auto)
		#expect(PasskeySource.default == .alwaysAsk)
	}

	@Test
	internal func aProfileFollowsTheAppUntilItChoosesOtherwise() {
		var settings = SignInSettings(autofill: .auto, passkeys: .applePasswords)
		settings.overrides[work].autofill = .chromium

		let chromium = SignInSources(.chromium).engineSuggestions
		#expect(settings.sources(for: work) == SignInSources(.chromium))
		#expect(settings.passkeys(for: work) == .applePasswords)
		#expect(settings.sources(for: home) == SignInSources(.auto))
		#expect(settings.fallbackRoute == .init(passkeys: .applePasswords, suggestions: SignInSources(.auto).engineSuggestions))
		#expect(settings.profileRoutes == [work: .init(passkeys: .applePasswords, suggestions: chromium)])

		// An app-wide change reaches the profile's route where it follows the app.
		settings.passkeys = .chromium
		#expect(settings.profileRoutes == [work: .init(passkeys: .chromium, suggestions: chromium)])

		// Choosing nothing for both forgets the profile.
		settings.overrides[work].autofill = nil
		#expect(settings.overrides.profiles.isEmpty)
		#expect(settings.profileRoutes.isEmpty)
	}

	@Test
	internal func overridesSurviveTheirSavedFormAndDropChoicesThisBuildDoesNotKnow() throws {
		var overrides = SignInOverrides()
		overrides[work] = .init(autofill: .passkeys, passkeys: .chromium)
		overrides[home] = .init(passkeys: .applePasswords)
		#expect(SignInOverrides(rawValue: overrides.rawValue) == overrides)

		// The Apple Passwords experiment's choice is known in its builds; other builds drop it, so
		// the profile follows the app.
		let saved = #"[{"profile":"\#(work.rawValue.uuidString)","autofill":"applePasswords","passkeys":"chromium"}]"#
		let read = try #require(SignInOverrides(rawValue: saved))
		#if APPLE_PASSWORDS_EXPERIMENT
		#expect(read[work] == .init(autofill: .applePasswords, passkeys: .chromium))
		#else
		#expect(read[work] == .init(autofill: nil, passkeys: .chromium))
		#endif
		let unknown = #"[{"profile":"\#(work.rawValue.uuidString)","autofill":"somethingNew","passkeys":"chromium"}]"#
		#expect(try #require(SignInOverrides(rawValue: unknown))[work] == .init(autofill: nil, passkeys: .chromium))
		#expect(SignInOverrides(rawValue: "not json") == nil)
	}

	/// DEV-1487: each DEV-1492 preset reads into sources, so nobody's list changes at the switch.
	@Test
	internal func eachPresetReadsIntoSources() {
		let everything = Set(SignInSource.offered)
		#expect(SignInSources(.auto).enabled == everything)
		#expect(!SignInSources(.auto).asksFirst)
		// The extension owning the field is a state now: the sources show behind Arx's key.
		#expect(SignInSources(.iCloudPasswords) == SignInSources(.auto))
		#expect(SignInSources(.chromium).enabled == [.saved, .typed, .listed])
		#expect(SignInSources(.passkeys).enabled == [.passkeys])
		#expect(SignInSources(.alwaysAsk).asksFirst)
		#expect(SignInSources(.alwaysAsk).enabled == everything)
		#if APPLE_PASSWORDS_EXPERIMENT
		#expect(SignInSources(.applePasswords).enabled == [.applePasswords])
		#else
		#expect(!everything.contains(.applePasswords))
		#endif
		// Every offered source is in the order once, whatever was saved.
		let odd = SignInSources(order: [.typed, .typed, .saved], enabled: [.saved])
		#expect(odd.order.count == SignInSource.allCases.count)
		#expect(Array(odd.order.prefix(2)) == [.typed, .saved])
		#expect(SignInSources.default == SignInSources(.auto))
	}

	/// A profile with its own sources keeps them; one with only its DEV-1492 preset reads that; the
	/// rest follow the default for profiles, which reads the app-wide preset until it's set.
	@Test
	internal func aProfilesSourcesComeFromItsOwnItsPresetOrTheDefault() throws {
		var settings = SignInSettings(autofill: .chromium)
		#expect(settings.sources(for: home) == SignInSources(.chromium))
		#expect(!settings.hasOwnSources(home))

		settings.defaultSources = SignInSources(enabled: [.passkeys, .saved], typedLimit: .three)
		#expect(settings.sources(for: home) == settings.defaultSources)

		settings.overrides[work].autofill = .passkeys
		#expect(settings.sources(for: work) == SignInSources(.passkeys))
		let own = SignInSources(order: [.saved, .passkeys], enabled: [.saved], typedLimit: .none)
		settings.overrides[work].sources = own
		#expect(settings.sources(for: work) == own)
		#expect(settings.hasOwnSources(work))

		// Saved and read back, the sources and the old preset beside them.
		let read = try #require(SignInOverrides(rawValue: settings.overrides.rawValue))
		#expect(read[work].sources == own)
		#expect(read[work].autofill == .passkeys)
	}

	/// The list's footer rows are switches (DEV-1487): Passkey from Another Device and Open Passwords
	/// on by default, Manage Passwords off (Max's defaults), and sources saved before a switch read
	/// it as its default.
	@Test
	internal func theFooterRowsFollowMaxsDefaults() throws {
		#expect(SignInSources.default.showsOpenPasswords)
		#expect(SignInSources.default.showsAnotherDevice)
		#expect(!SignInSources.default.engineSuggestions.contains(.hidesOpenPasswords))
		#expect(!SignInSources.default.engineSuggestions.contains(.hidesAnotherDevice))
		#expect(!SignInSources.default.showsManagePasswords)
		#expect(SignInSources.default.engineSuggestions.contains(.hidesManagePasswords))

		let older = #"{"order":["saved","passkeys"],"enabled":["saved"],"typedLimit":3,"asksFirst":false}"#
		let read = try JSONDecoder().decode(SignInSources.self, from: Data(older.utf8))
		#expect(read.showsOpenPasswords && read.showsAnotherDevice && !read.showsManagePasswords)
		#expect(read.typedLimit == .three)

		var off = SignInSources.default
		off.showsOpenPasswords = false
		off.showsAnotherDevice = false
		off.showsManagePasswords = false
		#expect(off.engineSuggestions.contains(.hidesManagePasswords))
		#expect(BrowserSignInSuggestions.hidesManagePasswords.rawValue == 1 << 29)
		#expect(off.engineSuggestions.contains(.hidesOpenPasswords))
		#expect(off.engineSuggestions.contains(.hidesAnotherDevice))
		#expect(BrowserSignInSuggestions.hidesOpenPasswords.rawValue == 1 << 27)
		#expect(BrowserSignInSuggestions.hidesAnotherDevice.rawValue == 1 << 28)
		#expect(try JSONDecoder().decode(SignInSources.self, from: JSONEncoder().encode(off)) == off)
	}

	/// The engine's route carries which sources are off, the typed-before limit and the order.
	@Test
	internal func theRouteCarriesSourcesLimitAndOrder() {
		let sources = SignInSources(order: [.saved, .passkeys, .typed, .listed, .applePasswords], enabled: [.saved, .passkeys], typedLimit: .three)
		let bits = sources.engineSuggestions
		#expect(bits.contains(.passwords))
		#expect(bits.contains(.passkeys))
		#expect(bits.contains(.hidesTyped))
		#expect(bits.contains(.hidesListed))
		#expect((bits.rawValue >> 9) & 0b111 == 3)
		var slots: [UInt32] = []
		for slot in 0 ..< 5 { slots.append((bits.rawValue >> (12 + 3 * UInt32(slot))) & 0b111) }
		#if APPLE_PASSWORDS_EXPERIMENT
		#expect(slots == [3, 2, 4, 5, 1])
		#else
		// Apple Passwords isn't offered: its slot is left out.
		#expect(slots == [3, 2, 4, 5, 0])
		#endif
		// Every limit in the menu has its own code in bits 9-11, All the 0 an older route sends.
		#expect(TypedLimit.menu == [.none, .one, .two, .three, .four, .five, .all])
		let codes = TypedLimit.menu.map { (BrowserSignInSuggestions.typedLimit($0).rawValue >> 9) & 0b111 }
		#expect(codes == [1, 2, 5, 3, 6, 4, 0])
		// Everything on leaves the hide bits clear; the default's one typed row is its code.
		let auto = SignInSources(.auto).engineSuggestions
		#expect(!auto.contains(.hidesTyped))
		#expect(!auto.contains(.hidesListed))
		#expect((auto.rawValue >> 9) & 0b111 == 2)
		var all = SignInSources(.auto)
		all.typedLimit = .all
		#expect((all.engineSuggestions.rawValue >> 9) & 0b111 == 0)
	}

	/// Max's defaults (DEV-1487, 10 December): Typed Before, Passkeys, (Apple Passwords,) Saved in
	/// Arx and From This Page, all on; one typed-before suggestion; the list doesn't ask first.
	@Test
	internal func theDefaultsAreMaxs() throws {
		let sources: SignInSources = .default
		#if APPLE_PASSWORDS_EXPERIMENT
		#expect(sources.order == [.typed, .passkeys, .applePasswords, .saved, .listed])
		#else
		#expect(sources.order.filter(SignInSource.offered.contains) == [.typed, .passkeys, .saved, .listed])
		#endif
		#expect(sources.enabled == Set(SignInSource.offered))
		#expect(sources.typedLimit == .one)
		#expect(!sources.asksFirst)
		#expect(sources.showsAnotherDevice && !sources.showsManagePasswords && sources.showsOpenPasswords)
		#expect(PasskeySource.default == .alwaysAsk)
		// Saved before the limit existed: the default's one.
		let older = #"{"order":["saved"],"enabled":["saved"]}"#
		#expect(try JSONDecoder().decode(SignInSources.self, from: Data(older.utf8)).typedLimit == .one)
	}

	/// Max (DEV-1487): the key, grouping and ask-first are regular; a normal build's route has them,
	/// never Apple Passwords or the Open Passwords row, and no key where no source is on.
	@Test
	internal func theRouteCarriesTheKeyGroupingAndAskFirstInEveryBuild() {
		let auto = SignInSources(.auto).engineSuggestions
		#expect(auto.contains(.keyButton))
		#expect(auto.contains(.otherSourcesBelow))
		#expect(!auto.contains(.sourcesFirst))

		var askFirst = SignInSources(.auto)
		askFirst.asksFirst = true
		#expect(askFirst.engineSuggestions.contains(.sourcesFirst))
		#expect(askFirst.engineSuggestions.contains(.keyButton))

		var nothing = SignInSources(.auto)
		nothing.enabled = []
		#expect(nothing.isEmpty)
		#expect(!nothing.engineSuggestions.contains(.keyButton))

		#if !APPLE_PASSWORDS_EXPERIMENT
		#expect(!auto.contains(.providerOnly))
		// Open Passwords only opens the Passwords app: on in every build (Max).
		#expect(!auto.contains(.hidesOpenPasswords))
		#expect(!SignInSources(.auto).offeredOrder.contains(.applePasswords))
		#endif
	}

	#if APPLE_PASSWORDS_EXPERIMENT
	@Test
	internal func applePasswordsRowsShowWhereTheChoiceOffersThem() {
		// DEV-1487: Apple Passwords and Auto offer Apple Passwords, and pairing until paired (Max:
		// Auto too); the other choices never do.
		#expect(AutofillSource.applePasswords.offersApplePasswords)
		#expect(AutofillSource.auto.offersApplePasswords)
		#expect(AutofillSource.alwaysAsk.offersApplePasswords)
		for source in [AutofillSource.chromium, .iCloudPasswords, .passkeys] {
			#expect(!source.offersApplePasswords)
		}
	}
	#endif

	@Test
	internal func theEngineGetsTheSameFlags() {
		let all: [BrowserSignInSuggestions] = [[], [.passwords], [.passkeys], [.passwords, .passkeys, .passwordsLast], [.providerOnly], [.sourcesFirst], [.otherSourcesBelow], [.keyButton]]
		for suggestions in all {
			#expect(ChromiumBrowserEngine.suggestions(suggestions).rawValue == suggestions.rawValue)
		}
		#expect(ChromiumSignInSuggestions.passwords.rawValue == 1)
		#expect(ChromiumSignInSuggestions.passkeys.rawValue == 2)
		#expect(ChromiumSignInSuggestions.passwordsLast.rawValue == 4)
		#expect(ChromiumSignInSuggestions.providerOnly.rawValue == 8)
		// sign_in_sources.h's kKeyButton (DEV-1487).
		#expect(ChromiumSignInSuggestions.keyButton.rawValue == 1 << 6)
		// The sources' bits ride through as they are (DEV-1487).
		let sources = SignInSources(order: [.saved, .typed], enabled: [.saved], typedLimit: .five).engineSuggestions
		#expect(ChromiumBrowserEngine.suggestions(sources).rawValue == sources.rawValue)
		#expect(BrowserSignInSuggestions.providerOnly.rawValue == 8)
	}
}
