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
		#expect(AutofillSource.auto.engineSuggestions == [.passwords, .passkeys])
		#expect(AutofillSource.chromium.engineSuggestions == [.passwords])
		#expect(AutofillSource.iCloudPasswords.engineSuggestions == [])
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
		#expect(settings.fallbackRoute == .init(passkeys: .applePasswords, suggestions: [.passwords, .passkeys]))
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

		// The Apple Passwords experiment adds an Autofill choice main doesn't have.
		let saved = #"[{"profile":"\#(work.rawValue.uuidString)","autofill":"applePasswords","passkeys":"chromium"}]"#
		let read = try #require(SignInOverrides(rawValue: saved))
		#expect(read[work] == .init(autofill: nil, passkeys: .chromium))
		#expect(SignInOverrides(rawValue: "not json") == nil)
	}

	@Test
	internal func theEngineGetsTheSameFlags() {
		let all: [BrowserSignInSuggestions] = [[], [.passwords], [.passkeys], [.passwords, .passkeys, .passwordsLast]]
		for suggestions in all {
			#expect(ChromiumBrowserEngine.suggestions(suggestions).rawValue == suggestions.rawValue)
		}
		#expect(ChromiumSignInSuggestions.passwords.rawValue == 1)
		#expect(ChromiumSignInSuggestions.passkeys.rawValue == 2)
		#expect(ChromiumSignInSuggestions.passwordsLast.rawValue == 4)
	}
}
