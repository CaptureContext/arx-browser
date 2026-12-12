import Foundation
@testable import PasswordsHelperClient
import Testing
import _ApplePasswordsHelper

/// DEV-1496 and DEV-1494: capabilities, strong passwords, saving and verification codes, against the
/// fake helper. Every password and code here is a fixture; nothing starts Apple's helper.
@Suite
internal struct PasswordsHelperGapsTests {
	private static let codes: [FakePasswordsHelper.OneTimeCode] = [
		.init(site: "example.com", username: "ada", source: "passwords", code: "111111"),
		.init(site: "example.com", username: "", source: "messages", code: "222222", guid: "G-2"),
		.init(site: "other.test", username: "linus", source: "passwords", code: "333333"),
	]

	@Test
	internal func capabilitiesNeedNoPairingAndDefaultToOff() async throws {
		let helper: FakePasswordsHelper = .init(capabilities: [
			"canFillOneTimeCodes": .bool(true), "supportsAutomaticStrongPasswords": .bool(true),
		])
		let session: PasswordsHelperSession = helper.session()
		#expect(try await session.capabilities() == .init(oneTimeCodes: true, strongPasswords: true))
		_ = try await session.capabilities()
		#expect(helper.requests.filter { $0.command == HelperCommand.getCapabilities.rawValue }.count == 1)

		let older: PasswordsHelperSession = FakePasswordsHelper().session()
		#expect(try await older.capabilities() == PasswordsHelperCapabilities())
	}

	@Test
	internal func strongPasswordComesFromTheHelperWithThePagesRules() async throws {
		let helper: FakePasswordsHelper = .init(
			capabilities: ["supportsAutomaticStrongPasswords": .bool(true)],
			strongPassword: "helper-abcdef-234567"
		)
		let session: PasswordsHelperSession = try await Self.paired(helper)
		let rules: PasswordsHelperPasswordRules = .init(passwordRules: "required: digit;", maxLength: 24)

		let suggested: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: rules)
		#expect(suggested == .init(password: "helper-abcdef-234567", fromHelper: true))
		#expect(String(describing: suggested) == "PasswordsHelperGeneratedPassword(<redacted>)")

		let asked: FakePasswordsHelper.Request? = helper.requests.last
		#expect(asked?.command == HelperCommand.getStrongPasswordSuggestions.rawValue)
		#expect(asked?.body?["passwordRules"]?.stringValue == "required: digit;")
		#expect(asked?.body?["maxLength"]?.int64Value == 24)
	}

	@Test
	internal func strongPasswordFallsBackWhenTheHelperCantOrIsntPaired() async throws {
		// Paired, but the helper doesn't say it makes them.
		let plain: FakePasswordsHelper = .init(capabilities: [:])
		let paired: PasswordsHelperSession = try await Self.paired(plain)
		#expect(try await paired.strongPassword(site: "example.com", rules: .init()) == .init(password: "fallback-abcdef-234567", fromHelper: false, fallback: .notOffered))
		#expect(!plain.requests.contains { $0.command == HelperCommand.getStrongPasswordSuggestions.rawValue })

		// Says it does but answers with nothing usable.
		let silent: FakePasswordsHelper = .init(capabilities: ["supportsAutomaticStrongPasswords": .bool(true)])
		let session: PasswordsHelperSession = try await Self.paired(silent)
		#expect(try await session.strongPassword(site: "example.com", rules: .init()).fromHelper == false)
		#expect(await session.state == .paired)

		// Not paired: nothing reaches the helper.
		let unpaired: FakePasswordsHelper = .init()
		#expect(try await unpaired.session().strongPassword(site: "example.com", rules: .init()).fromHelper == false)
		#expect(unpaired.requests.isEmpty)
	}

	@Test
	internal func publicGeneratorMakesAppleFormatPasswords() async throws {
		let password: String = try #require(PasswordsHelperSession.publicStrongPassword())
		let groups: [Substring] = password.split(separator: "-")
		#expect(groups.count >= 3)
		#expect(password.count >= 15)
	}

	@Test
	internal func filledPasswordsAndSavesAreReported() async throws {
		let helper: FakePasswordsHelper = .init()
		let session: PasswordsHelperSession = try await Self.paired(helper)

		try await session.didFillGeneratedPassword(site: "example.com", password: "fixture-abcdef-234567")
		#expect(helper.requests.last?.command == HelperCommand.didFillGeneratedPassword.rawValue)
		#expect(helper.requests.last?.body?["PWD"]?.stringValue == "fixture-abcdef-234567")

		try await session.save(site: "example.com", username: "ada", password: "fixture-abcdef-234567")
		let saved: FakePasswordsHelper.Request? = helper.requests.last
		#expect(saved?.command == HelperCommand.setPasswordForLoginNameAndURL.rawValue)
		#expect(saved?.body?["NURL"]?.stringValue == "example.com")
		#expect(saved?.body?["NUSR"]?.stringValue == "ada")
		#expect(saved?.body?["ACT"]?.int64Value == Int64(HelperAction.maybeAdd.rawValue))
	}

	@Test
	internal func codesListWithoutTheCodeThenRevealOnePick() async throws {
		let helper: FakePasswordsHelper = .init(oneTimeCodes: Self.codes)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let offered: [PasswordsHelperOneTimeCode] = try await session.oneTimeCodes(site: "example.com")
		#expect(offered == [
			.init(username: "ada", site: "example.com", source: .passwords),
			.init(username: "", site: "example.com", source: .messages, id: "G-2"),
		])
		#expect(helper.requests.last?.body?["ACT"]?.int64Value == Int64(HelperAction.ghostSearch.rawValue))
		#expect(helper.requests.last?.body?["frameURLs"] == .array([.string("https://example.com")]))

		let fromMessages: PasswordsHelperCode = try await session.oneTimeCode(site: "example.com", for: offered[1])
		#expect(fromMessages == .init(code: "222222", id: "G-2"))
		#expect(String(describing: fromMessages) == "PasswordsHelperCode(<redacted>)")
		let fromPasswords: PasswordsHelperCode = try await session.oneTimeCode(site: "example.com", for: offered[0])
		#expect(fromPasswords.code == "111111")

		try await session.didFillOneTimeCode(site: "example.com", id: "G-2")
		#expect(helper.requests.last?.command == HelperCommand.didFillOneTimeCode.rawValue)
		#expect(helper.requests.last?.body?["oneTimeCode"]?["guid"]?.stringValue == "G-2")
		#expect(helper.requests.last?.body?["guid"] == nil)

		// A code from Apple Passwords has no id: nothing is reported, so the helper never takes a
		// report for a request for the code and asks for Touch ID again.
		let sent: Int = helper.requests.count
		try await session.didFillOneTimeCode(site: "example.com", id: nil)
		#expect(helper.requests.count == sent)

		#expect(try await session.oneTimeCodes(site: "nothing.test") == [])
	}

	private static func paired(_ helper: FakePasswordsHelper) async throws -> PasswordsHelperSession {
		let session: PasswordsHelperSession = helper.session()
		try await session.beginPairing()
		try await session.finishPairing(code: helper.code)
		return session
	}
}
