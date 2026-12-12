import Foundation
@testable import PasswordsHelperClient
import Synchronization
import Testing
import _ApplePasswordsHelper

/// DEV-1532: Use Strong Password stays quick when the helper doesn't answer. On 12 Dec the helper
/// answered neither reports nor, apparently, strong-password requests, and every fill waited for the
/// last report's 30-second timeout on the helper's one pipe. Fixtures and the fake helper only.
@Suite(.serialized)
internal struct PasswordsHelperSpeedTests {
	/// Well under ``timing``'s request timeout, which every fill waited out before, and loose enough
	/// for a busy test machine.
	private static let quickly: Duration = .seconds(2)

	/// Short enough for tests; the shape of the live timing. A request the fake never answers waits
	/// the whole `request` time, as a report did.
	private static let timing: PasswordsHelperSession.Timing = .init(
		request: .seconds(10),
		quick: .milliseconds(800),
		strongPasswordDeadline: .milliseconds(100)
	)

	@Test
	internal func aFillDoesntWaitForAReportTheHelperNeverAnswers() async throws {
		let helper: FakePasswordsHelper = .init(
			capabilities: ["supportsAutomaticStrongPasswords": .bool(true)],
			strongPassword: "helper-abcdef-234567",
			unanswered: [HelperCommand.didFillGeneratedPassword.rawValue]
		)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let reported: ContinuousClock.Instant = .now
		try await session.didFillGeneratedPassword(site: "example.com", password: "fixture-abcdef-234567")
		#expect(reported.duration(to: .now) < Self.quickly)
		#expect(helper.requests.last?.command == HelperCommand.didFillGeneratedPassword.rawValue)

		let started: ContinuousClock.Instant = .now
		let suggested: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
		#expect(started.duration(to: .now) < Self.quickly)
		#expect(suggested == .init(password: "helper-abcdef-234567", fromHelper: true))
	}

	@Test
	internal func aFillFallsBackAtTheDeadlineWhenTheHelperNeverAnswers() async throws {
		let helper: FakePasswordsHelper = .init(
			capabilities: ["supportsAutomaticStrongPasswords": .bool(true)],
			unanswered: [HelperCommand.getStrongPasswordSuggestions.rawValue, HelperCommand.didFillGeneratedPassword.rawValue]
		)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let started: ContinuousClock.Instant = .now
		let first: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
		#expect(started.duration(to: .now) < Self.quickly)
		#expect(first == .init(password: "fallback-abcdef-234567", fromHelper: false, fallback: .deadline))

		// Once the helper's request times out, later fills don't ask it again in this run.
		try await Task.sleep(for: .milliseconds(1500))
		let asked: Int = helper.requests.count { $0.command == HelperCommand.getStrongPasswordSuggestions.rawValue }
		let again: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
		#expect(again.fallback == .helperDidntBefore)
		#expect(helper.requests.count { $0.command == HelperCommand.getStrongPasswordSuggestions.rawValue } == asked)
		#expect(await session.state == .paired)
	}

	@Test
	internal func twoQuickPicksDontWaitOnEachOther() async throws {
		let helper: FakePasswordsHelper = .init(
			capabilities: ["supportsAutomaticStrongPasswords": .bool(true)],
			unanswered: [HelperCommand.getStrongPasswordSuggestions.rawValue]
		)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let started: ContinuousClock.Instant = .now
		async let first = session.strongPassword(site: "example.com", rules: .init())
		async let second = session.strongPassword(site: "example.com", rules: .init())
		let both: [PasswordsHelperGeneratedPassword] = try await [first, second]
		#expect(started.duration(to: .now) < Self.quickly)
		#expect(both.allSatisfy { !$0.fromHelper })
	}

	@Test
	internal func aReplyWithoutAPasswordSaysWhyAndIsntAskedAgain() async throws {
		let helper: FakePasswordsHelper = .init(capabilities: ["supportsAutomaticStrongPasswords": .bool(true)])
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let first: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
		#expect(first.fallback == .status(HelperStatus.unknownAction.code))
		#expect(String(describing: first.fallback) .contains("status"))

		let again: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
		#expect(again.fallback == .helperDidntBefore)
		#expect(helper.requests.count { $0.command == HelperCommand.getStrongPasswordSuggestions.rawValue } == 1)
	}

	@Test
	internal func codeReportsArePostedToo() async throws {
		let helper: FakePasswordsHelper = .init(unanswered: [HelperCommand.didFillOneTimeCode.rawValue])
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let started: ContinuousClock.Instant = .now
		try await session.didFillOneTimeCode(site: "example.com", id: "G-2")
		#expect(started.duration(to: .now) < Self.quickly)
		#expect(helper.requests.last?.command == HelperCommand.didFillOneTimeCode.rawValue)
	}

	/// The helper's real reply to 20 has no STATUS; Arx refused it as unreadable before, and every
	/// fill fell back to Security's generator.
	@Test
	internal func theHelpersStatuslessReplyIsUsed() async throws {
		let helper: FakePasswordsHelper = .init(
			capabilities: ["supportsAutomaticStrongPasswords": .bool(true)],
			strongPassword: "helper-abcdef-234567"
		)
		let session: PasswordsHelperSession = try await Self.paired(helper)
		let suggested: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "localhost", rules: .init(maxLength: 40))
		#expect(suggested == .init(password: "helper-abcdef-234567", fromHelper: true))
		let asked: JSONValue? = helper.requests.last { $0.command == HelperCommand.getStrongPasswordSuggestions.rawValue }?.body
		#expect(asked?["URL"]?.stringValue == "localhost")
		#expect(asked?["ACT"] == nil)
	}

	/// What Max's next run logs: each request's command, ACT, time and the reply's cmd, status and
	/// key names, and Hello's capabilities, but never a password.
	@Test
	internal func diagnosticsNameCommandsAndKeysButNeverValues() async throws {
		let lines: Lines = .init()
		let helper: FakePasswordsHelper = .init(
			capabilities: ["supportsAutomaticStrongPasswords": .bool(true), "canFillOneTimeCodes": .bool(false)],
			strongPassword: "helper-abcdef-234567"
		)
		let session: PasswordsHelperSession = helper.session(timing: Self.timing, diagnose: { line in lines.append(line) })
		try await session.beginPairing()
		try await session.finishPairing(code: helper.code)

		let suggested = try await session.strongPassword(site: "example.com", rules: .init())
		try await session.didFillGeneratedPassword(site: "example.com", password: suggested.password)

		let log: [String] = lines.all
		#expect(log.contains { $0.contains("Hello says supportsAutomaticStrongPasswords true, canFillOneTimeCodes false") })
		#expect(log.contains { $0.contains("GET_STRONG_PASSWORD_SUGGESTIONS (20), ACT none, answered as cmd 20") })
		#expect(log.contains { $0.contains("GET_STRONG_PASSWORD_SUGGESTIONS (20) reply status 0, keys [alphanumericPassword, typablePassword]") })
		#expect(log.contains { $0.contains("posted DID_FILL_GENERATED_PASSWORD (21), ACT 3") })
		#expect(!log.contains { $0.contains("helper-abcdef-234567") || $0.contains("alnum0fixture1x") || $0.contains("example.com") })
	}

	/// Max's run on 12 Dec, 16:36: paired, a login lookup, then Use Strong Password. The macOS 27.3
	/// helper's Hello sends `supportsAutomaticStrongPasswords` as `1`; read strictly, that failed the
	/// whole reply in 0 ms, 20 was never sent and every password came from Security's generator.
	@Test
	internal func theMacOS27HelloLeadsToTheHelpersOwnPassword() async throws {
		let lines: Lines = .init()
		let helper: FakePasswordsHelper = .init(
			accounts: [.init(site: "example.com", username: "ada", password: "fixture-abcdef-234567")],
			capabilities: FakePasswordsHelper.macOS27Capabilities,
			strongPassword: "helper-abcdef-234567"
		)
		let session: PasswordsHelperSession = helper.session(timing: Self.timing, diagnose: { line in lines.append(line) })
		try await session.beginPairing()
		try await session.finishPairing(code: helper.code)
		_ = try await session.logins(site: "example.com")

		for _ in 0 ..< 2 {
			let suggested: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
			#expect(suggested == .init(password: "helper-abcdef-234567", fromHelper: true))
			try await session.didFillGeneratedPassword(site: "example.com", password: suggested.password)
		}

		#expect(helper.requests.map(\.command).filter { $0 == HelperCommand.getCapabilities.rawValue }.count == 1)
		#expect(helper.requests.map(\.command).filter { $0 == HelperCommand.getStrongPasswordSuggestions.rawValue }.count == 2)
		let log: [String] = lines.all
		#expect(log.contains { $0.contains("GET_CAPABILITIES (14), ACT none, answered as cmd 14") })
		#expect(log.contains { $0.contains("Hello says supportsAutomaticStrongPasswords true, canFillOneTimeCodes true, canSaveAccountWithEmptyUserName true") })
		#expect(!log.contains { $0.contains("unexpectedReply") })
		#expect(try await session.capabilities() == .init(oneTimeCodes: true, strongPasswords: true, savesWithoutUsername: true))
	}

	/// A Hello Arx can't read doesn't stop Arx asking for the helper's password, and the log says
	/// what the reply looked like: its cmd, status and key names, never a value.
	@Test
	internal func aHelloArxCantReadStillAsksForTheHelpersPassword() async throws {
		let lines: Lines = .init()
		let helper: FakePasswordsHelper = .init(
			helloFrame: .object([
				"cmd": .string("fourteen"),
				"capabilities": .object(["supportsAutomaticStrongPasswords": .string("fixture-value-never-logged")]),
			]),
			strongPassword: "helper-abcdef-234567"
		)
		let session: PasswordsHelperSession = helper.session(timing: Self.timing, diagnose: { line in lines.append(line) })
		try await session.beginPairing()
		try await session.finishPairing(code: helper.code)

		let suggested: PasswordsHelperGeneratedPassword = try await session.strongPassword(site: "example.com", rules: .init())
		#expect(suggested == .init(password: "helper-abcdef-234567", fromHelper: true))
		#expect(helper.requests.contains { $0.command == HelperCommand.getStrongPasswordSuggestions.rawValue })

		let log: [String] = lines.all
		#expect(log.contains {
			$0.contains("GET_CAPABILITIES (14), ACT none, no answer (unexpectedReply) after")
				&& $0.contains("the reply: cmd not a number, STATUS none, keys [capabilities, cmd], capabilities [supportsAutomaticStrongPasswords]")
		})
		#expect(log.contains { $0.contains("capabilities failed (unexpectedReply), asking the helper anyway") })
		#expect(!log.contains { $0.contains("fixture-value-never-logged") || $0.contains("helper-abcdef-234567") })
	}

	private final class Lines: Sendable {
		private let lines: Mutex<[String]> = .init([])
		func append(_ line: String) { lines.withLock { $0.append(line) } }
		var all: [String] { lines.withLock { $0 } }
	}

	private static func paired(_ helper: FakePasswordsHelper) async throws -> PasswordsHelperSession {
		let session: PasswordsHelperSession = helper.session(timing: timing)
		try await session.beginPairing()
		try await session.finishPairing(code: helper.code)
		return session
	}
}
