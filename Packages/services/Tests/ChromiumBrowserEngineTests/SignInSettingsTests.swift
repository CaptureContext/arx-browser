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
		#if APPLE_PASSWORDS_EXPERIMENT
		// Experiment builds (DEV-1487): Auto puts saved passwords below Apple Passwords' rows, and
		// Apple Passwords keeps every row of the engine's own out of sign-in fields.
		// Both show Arx's key where iCloud Passwords owns the field.
		#expect(AutofillSource.auto.engineSuggestions == [.passwords, .passkeys, .passwordsLast, .otherSourcesBelow, .keyButton])
		#expect(AutofillSource.applePasswords.engineSuggestions == [.providerOnly])
		// "Always ask" offers what Auto does, grouped by source.
		#expect(AutofillSource.alwaysAsk.engineSuggestions == [.passwords, .passkeys, .sourcesFirst, .keyButton])
		#else
		#expect(AutofillSource.auto.engineSuggestions == [.passwords, .passkeys])
		#expect(AutofillSource.allCases == [.auto, .chromium, .iCloudPasswords, .passkeys])
		#endif
		#expect(AutofillSource.chromium.engineSuggestions == [.passwords])
		#if APPLE_PASSWORDS_EXPERIMENT
		// Only Arx's key, where the extension owns the field.
		#expect(AutofillSource.iCloudPasswords.engineSuggestions == [.keyButton])
		#else
		#expect(AutofillSource.iCloudPasswords.engineSuggestions == [])
		#endif
		#expect(AutofillSource.passkeys.engineSuggestions == [.passkeys])
		#expect(AutofillSource.default == .auto)
		#expect(PasskeySource.default == .alwaysAsk)
	}

	@Test
	internal func aProfileFollowsTheAppUntilItChoosesOtherwise() {
		var settings = SignInSettings(autofill: .auto, passkeys: .applePasswords)
		settings.overrides[work].autofill = .chromium

		#expect(settings.autofill(for: work) == .chromium)
		#expect(settings.passkeys(for: work) == .applePasswords)
		#expect(settings.autofill(for: home) == .auto)
		#expect(settings.fallbackRoute == .init(passkeys: .applePasswords, suggestions: AutofillSource.auto.engineSuggestions))
		#expect(settings.profileRoutes == [work: .init(passkeys: .applePasswords, suggestions: [.passwords])])

		// An app-wide change reaches the profile's route where it follows the app.
		settings.passkeys = .chromium
		#expect(settings.profileRoutes == [work: .init(passkeys: .chromium, suggestions: [.passwords])])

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
		#expect(BrowserSignInSuggestions.providerOnly.rawValue == 8)
	}
}
