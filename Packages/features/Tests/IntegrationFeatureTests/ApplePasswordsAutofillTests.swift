@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import CoreGraphics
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
	internal func typingNarrowsTheAccountsBestMatchFirst() {
		let pair: BrowserAutofillItem = .init(id: .max, kind: .applePassword, title: "Pair with Passwords…")
		let ada: BrowserAutofillItem = .init(id: .max - 1, kind: .applePassword, title: "ada@example.com")
		let grace: BrowserAutofillItem = .init(id: .max - 2, kind: .applePassword, title: "Grace.Ada")
		let linus: BrowserAutofillItem = .init(id: .max - 3, kind: .applePassword, title: "linus")
		let all = [ada, grace, linus]

		#expect(ApplePasswordsAutofill.filter(all, pairID: nil, value: "") == all)
		#expect(ApplePasswordsAutofill.filter(all, pairID: nil, value: "  ") == all)
		#expect(ApplePasswordsAutofill.filter(all, pairID: nil, value: "ADA") == [ada, grace])
		#expect(ApplePasswordsAutofill.filter(all, pairID: nil, value: "g") == [grace])
		#expect(ApplePasswordsAutofill.filter(all, pairID: nil, value: "zed").isEmpty)

		// Pairing shows for an empty field only.
		#expect(ApplePasswordsAutofill.filter([pair], pairID: pair.id, value: "") == [pair])
		#expect(ApplePasswordsAutofill.filter([pair], pairID: pair.id, value: "pa").isEmpty)
	}

	@Test
	internal func theProbeReadsAFieldInViewPoints() throws {
		// A page zoomed to 150% on a 2× screen.
		let json = #"{"password":false,"value":"ada","rtl":false,"x":10,"y":20,"width":200,"height":30,"ratio":3}"#
		let field = try #require(ApplePasswordsAutofill.loginField(json: json, backingScale: 2))
		#expect(field.bounds == CGRect(x: 15, y: 30, width: 300, height: 45))
		#expect(field.value == "ada")
		#expect(!field.isPassword)
		#expect(!field.isRightToLeft)
	}

	@Test
	internal func aPasswordFieldsValueIsNeverKept() throws {
		let json = #"{"password":true,"value":"leaked","rtl":true,"x":0,"y":0,"width":100,"height":20,"ratio":2}"#
		let field = try #require(ApplePasswordsAutofill.loginField(json: json, backingScale: 2))
		#expect(field.value.isEmpty)
		#expect(field.isPassword)
		#expect(field.isRightToLeft)

		// The script itself never reads it, and skips fields for a new password.
		#expect(ApplePasswordsAutofill.probeScript.contains(#"value: password ? "" : String(active.value).slice(0, 256)"#))
		#expect(ApplePasswordsAutofill.probeScript.contains(#"if (complete.includes("new-password")) return null;"#))
	}

	@Test
	internal func malformedProbeAnswersAreNotLoginFields() {
		for json in [
			"null",
			#"{"password":false}"#,
			#"{"password":false,"value":"","rtl":false,"x":0,"y":0,"width":-1,"height":20,"ratio":2}"#,
			#"{"password":false,"value":"","rtl":false,"x":0,"y":0,"width":1,"height":20,"ratio":0}"#,
		] {
			#expect(ApplePasswordsAutofill.loginField(json: json, backingScale: 2) == nil)
		}
		#expect(ApplePasswordsAutofill.loginField(
			json: #"{"password":false,"value":"","rtl":false,"x":0,"y":0,"width":1,"height":20,"ratio":2}"#,
			backingScale: 0
		) == nil)
	}

	@Test
	internal func theArrowKeysFollowTheListsOrder() {
		let password: BrowserAutofillItem = .init(id: 0, kind: .password, title: "ada")
		let manage: BrowserAutofillItem = .init(id: 1, kind: .manage(.passwords), title: "Manage")
		let apple: BrowserAutofillItem = .init(id: .max - 1, kind: .applePassword, title: "grace")

		// Arx's rows come after the engine's Manage row in the list it's sent, but show above it.
		#expect(AutofillSuggestionList.order([password, manage, apple]).map(\.id) == [0, .max - 1, 1])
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
