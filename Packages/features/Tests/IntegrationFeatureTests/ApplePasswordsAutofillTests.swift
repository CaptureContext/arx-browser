@testable import AppFeature
import BrowserCore
import BrowserEngineClient
import _ComposableArchitecture
import CoreGraphics
import Foundation
import JavaScriptCore
import SettingsFeature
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
	internal func aBusyPageIsAskedAgainNotTakenForNoLoginField() async {
		// Google's sign-in focuses its field as the page loads, while Arx reads the page's language
		// in the same world: the engine answers busy, and the probe used to show nothing.
		var attempts: Int = 0
		let json: String? = await ApplePasswordsAutofill.answer(clock: ImmediateClock()) { () throws(BrowserDeveloperFailure) in
			attempts += 1
			if attempts < 3 { throw .busy }
			return .value("{}")
		}
		#expect(json == "{}")
		#expect(attempts == 3)

		// A page that stays busy gives up in the end.
		var busyTries: Int = 0
		let busy: String? = await ApplePasswordsAutofill.answer(clock: ImmediateClock()) { () throws(BrowserDeveloperFailure) in
			busyTries += 1
			throw .busy
		}
		#expect(busy == nil)
		#expect(busyTries == BrowserEngineClient.busyRetries + 1)

		// Any other failure isn't asked again.
		var otherTries: Int = 0
		let unsupported: String? = await ApplePasswordsAutofill.answer(clock: ImmediateClock()) { () throws(BrowserDeveloperFailure) in
			otherTries += 1
			throw .unsupported
		}
		#expect(unsupported == nil)
		#expect(otherTries == 1)
	}

	/// A page like Google's sign-in: an email field marked `username webauthn` with focus, and a
	/// password field later in the form.
	private static let googleLikePage: String = #"""
	class Event { constructor(type) { this.type = type; } }
	class HTMLInputElement {
	  constructor(type, autocomplete) {
	    this.type = type; this.autocomplete = autocomplete; this.disabled = false; this.readOnly = false;
	    this.form = null; this.shadowRoot = null; this.events = []; this._value = "";
	  }
	  get value() { return this._value; }
	  set value(value) { this._value = value; }
	  getAttribute(name) { return name === "type" ? this.type : name === "autocomplete" ? this.autocomplete : null; }
	  getBoundingClientRect() { return { x: 10, y: 20, width: 200, height: 30 }; }
	  getClientRects() { return [1]; }
	  dispatchEvent(event) { this.events.push(event.type); }
	}
	var email = new HTMLInputElement("email", "username webauthn");
	var password = new HTMLInputElement("password", "current-password");
	var document = { activeElement: email, querySelectorAll: (selector) => selector === "input[type=password]" ? [password] : [email, password] };
	var window = { devicePixelRatio: 2 };
	var location = { hostname: "accounts.example.com" };
	var getComputedStyle = () => ({ direction: "ltr" });
	"""#

	/// Runs `script` as the engine does: the body of a function, whose value comes back as JSON.
	private static func run(_ script: String, in context: JSContext) -> String? {
		let value: JSValue? = context.evaluateScript("JSON.stringify((function() {\n\(script)\n})())")
		guard let value, !value.isUndefined, !value.isNull else { return nil }
		return value.toString()
	}

	@Test
	internal func theScriptsReturnTheirValueAsTheEnginesFunctionBodies() throws {
		let context: JSContext = try #require(JSContext())
		context.evaluateScript(Self.googleLikePage)

		// The probe finds the focused email field.
		let json: String = try #require(Self.run(ApplePasswordsAutofill.probeScript, in: context))
		let field = try #require(ApplePasswordsAutofill.loginField(json: json, backingScale: 2))
		#expect(!field.isPassword)
		#expect(field.bounds == CGRect(x: 10, y: 20, width: 200, height: 30))

		// The fill puts the account into both fields and says it did.
		let fill: String = ApplePasswordsAutofill.fillScript(host: "accounts.example.com", username: "ada", password: "secret")
		#expect(Self.run(fill, in: context) == "true")
		#expect(context.evaluateScript("email.value + '|' + password.value")?.toString() == "ada|secret")
		#expect(context.evaluateScript("email.events.join(',')")?.toString() == "input,change")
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
	internal func applePasswordsRowsSitAboveTheSavedPasswordsAutoPutsLast() {
		let passkey: BrowserAutofillItem = .init(id: 0, kind: .passkey, title: "ada")
		let password: BrowserAutofillItem = .init(id: 1, kind: .password, title: "ada")
		let manage: BrowserAutofillItem = .init(id: 2, kind: .manage(.passwords), title: "Manage")

		// Auto (DEV-1492): passkeys, Apple Passwords, then the profile's saved passwords.
		#expect(AutofillSuggestionList.applePasswordsIndex(in: [passkey, password, manage]) == 1)
		// No saved passwords: above the Manage row.
		#expect(AutofillSuggestionList.applePasswordsIndex(in: [passkey, manage]) == 1)
		// Apple Passwords chosen: the engine shows nothing.
		#expect(AutofillSuggestionList.applePasswordsIndex(in: []) == 0)
		#expect(AutofillSuggestionList.applePasswordsIndex(in: [passkey]) == 1)
	}

	@Test
	internal func theApplePasswordsChoiceIsInBothPickers() {
		// Settings › General › Autofill and each profile's choice list every case.
		#expect(AutofillSource.allCases.contains(.applePasswords))
		#expect(!AutofillSource.applePasswords.title.isEmpty)
		#expect(AutofillSource.applePasswords.title != AutofillSource.auto.title)
	}
}
