import BrowserEngineClient
import ChromiumEngine
import Foundation
import Testing

@testable import ChromiumBrowserEngine

/// DEV-1442, DEV-1488: the engine's passkey sheet reaches the app as its own type.
@MainActor
internal struct ChromiumPasskeySheetMappingTests {
	@Test
	internal func aSheetMapsEmptyLabelsToNoButtonAndKeepsEveryRoute() throws {
		let native = ChromiumPasskeySheet(
			token: 9,
			revision: 3,
			step: "mechanisms",
			stage: "kMechanismSelection",
			site: "example.com",
			title: "Choose how to sign in",
			cancel: "Cancel",
			mechanisms: [
				.init(name: "Apple Passwords", kind: "applePasswords"),
				.init(name: "Security key", kind: "securityKey"),
				.init(name: "Something new", kind: "fromALaterEngine"),
			],
			priority: 7
		)
		let sheet = try #require(ChromiumBrowserEngine.sheet(native))
		#expect(sheet.step == .mechanisms)
		#expect(sheet.cancelTitle == "Cancel")
		#expect(sheet.acceptTitle == nil)
		#expect(sheet.backTitle == nil)
		#expect(sheet.mechanisms.map(\.kind) == [.applePasswords, .securityKey, .other])
		// An index past the list isn't a priority.
		#expect(sheet.priority == nil)
	}

	@Test
	internal func aPinStepKeepsItsModeAndAttempts() throws {
		let native = ChromiumPasskeySheet(
			token: 1,
			step: "pin",
			pin: .init(mode: "setup", minimumLength: 6, attempts: -1)
		)
		let sheet = try #require(ChromiumBrowserEngine.sheet(native))
		#expect(sheet.pin == .init(mode: .setup, minimumLength: 6, attemptsLeft: nil))
	}

	/// DEV-1504: a security key that works while the code is up reaches the sheet.
	@Test
	internal func theQRStepKeepsWhetherASecurityKeyWorksToo() throws {
		let both = try #require(ChromiumBrowserEngine.sheet(.init(token: 1, step: "phone", qr: "FIDO:/1", securityKey: true)))
		#expect(both.phoneCode == "FIDO:/1")
		#expect(both.acceptsSecurityKey)
		let phone = try #require(ChromiumBrowserEngine.sheet(.init(token: 1, step: "phone", qr: "FIDO:/1")))
		#expect(!phone.acceptsSecurityKey)
	}

	@Test
	internal func aStepFromALaterEngineShowsAsAMessage() {
		#expect(ChromiumBrowserEngine.sheet(.init(token: 1, step: "somethingNew"))?.step == .message)
	}

	@Test
	internal func theSettingMapsToTheEnginesNumbers() {
		#expect(PasskeySource.allCases.map { ChromiumBrowserEngine.source($0).rawValue } == [0, 1, 2])
		#expect(PasskeySource.default == .alwaysAsk)
	}
}
