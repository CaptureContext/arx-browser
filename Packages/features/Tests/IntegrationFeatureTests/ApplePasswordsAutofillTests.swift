@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import Foundation
import Testing

/// DEV-1487: Apple Passwords rows in autofill, an experiment on its own branch.
@MainActor
@Suite
internal struct ApplePasswordsAutofillTests {
	@Test
	internal func appleLoginsJoinOnlyLoginFields() {
		let password: BrowserAutofillItem = .init(id: 0, kind: .password, title: "ada")
		let passkey: BrowserAutofillItem = .init(id: 0, kind: .passkey, title: "ada")
		let managePasswords: BrowserAutofillItem = .init(id: 1, kind: .manage(.passwords), title: "Manage")
		let address: BrowserAutofillItem = .init(id: 0, kind: .address, title: "1 Infinite Loop")
		let manageAddresses: BrowserAutofillItem = .init(id: 1, kind: .manage(.addresses), title: "Manage")
		let typed: BrowserAutofillItem = .init(id: 0, kind: .text, title: "hello")

		#expect(ApplePasswordsAutofill.isLoginField([password]))
		#expect(ApplePasswordsAutofill.isLoginField([passkey]))
		#expect(ApplePasswordsAutofill.isLoginField([typed, managePasswords]))
		#expect(!ApplePasswordsAutofill.isLoginField([address, manageAddresses]))
		#expect(!ApplePasswordsAutofill.isLoginField([typed]))
		#expect(!ApplePasswordsAutofill.isLoginField([]))
	}

	@Test
	internal func theFillScriptQuotesWhatItFillsAndChecksTheHost() throws {
		let script: String = ApplePasswordsAutofill.fillScript(
			host: "example.com",
			username: "ada\"); alert(1); (\"",
			password: "p\\a\"s\ns</script>"
		)

		#expect(script.contains(#"if (location.hostname !== "example.com") return false;"#))
		#expect(script.contains(#"set(account, "ada\"); alert(1); (\"");"#))
		#expect(script.contains(#"set(password, "p\\a\"s\ns<\/script>");"#))
	}

	@Test
	internal func noProfileOffersApplePasswordsByDefault() throws {
		#expect(BrowserPreferences().applePasswordsProfileID == nil)

		// Preferences saved before the setting existed.
		var saved: BrowserPreferences = .init()
		saved.applePasswordsProfileID = .init(rawValue: UUID())
		var object = try #require(
			JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any]
		)
		#expect(object.removeValue(forKey: "applePasswordsProfileID") != nil)
		let older: Data = try JSONSerialization.data(withJSONObject: object)
		let decoded: BrowserPreferences = try JSONDecoder().decode(BrowserPreferences.self, from: older)
		#expect(decoded.applePasswordsProfileID == nil)
		#expect(decoded.general.applePasswordsProfileID == nil)
	}

	@Test
	internal func theChosenProfileSurvivesSaving() throws {
		let profileID: Profile.ID = .init(rawValue: UUID())
		var preferences: BrowserPreferences = .init()
		preferences.general.applePasswordsProfileID = profileID

		let data: Data = try JSONEncoder().encode(preferences)
		let decoded: BrowserPreferences = try JSONDecoder().decode(BrowserPreferences.self, from: data)
		#expect(decoded.applePasswordsProfileID == profileID)
	}
}
