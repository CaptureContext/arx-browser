import Foundation
import Synchronization
@testable import PasswordsHelperClient
import Testing
import _ApplePasswordsHelper
import _TestSupport

/// DEV-1487: the pairing and the searches, against a fake helper that does the helper's side of
/// SRP-6a and encrypts its replies. Nothing here starts Apple's helper.
@Suite
internal struct PasswordsHelperTests {
	private static let accounts: [FakePasswordsHelper.Account] = [
		.init(site: "example.com", username: "ada", password: "fake-password-1"),
		.init(site: "example.com", username: "grace", password: "fake-password-2"),
		.init(site: "other.test", username: "linus", password: "fake-password-3"),
	]

	@Test
	internal func pairsWithTheCodeAndSaysItIsArx() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = helper.session()
		#expect(await session.state == .notPaired)

		try await session.beginPairing()
		#expect(await session.state == .waitingForCode)

		try await session.finishPairing(code: "123 456")
		#expect(await session.state == .paired)

		#expect(helper.requests.map(\.browser) == ["Arx", "Arx"])
	}

	@Test
	internal func listsAccountNamesWithoutAskingForPasswords() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let logins: [PasswordsHelperLogin] = try await session.logins(site: "example.com")
		#expect(logins == [
			.init(username: "ada", site: "example.com"),
			.init(username: "grace", site: "example.com"),
		])

		// A metadata-only search: `ACT` 5, no user name, nothing that returns a secret.
		let search: FakePasswordsHelper.Request? = helper.requests.last
		#expect(search?.command == HelperCommand.getLoginNamesForURL.rawValue)
		#expect(search?.body?["ACT"]?.int64Value == Int64(HelperAction.ghostSearch.rawValue))
		#expect(search?.body?["USR"] == nil)
	}

	@Test
	internal func fetchesOnlyThePickedAccountsPassword() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		let secret: PasswordsHelperSecret = try await session.password(site: "example.com", username: "grace")
		#expect(secret == .init(username: "grace", password: "fake-password-2"))

		let search: FakePasswordsHelper.Request? = helper.requests.last
		#expect(search?.command == HelperCommand.getPasswordForLoginName.rawValue)
		#expect(search?.body?["USR"]?.stringValue == "grace")
		#expect(search?.body?["URL"]?.stringValue == "example.com")
	}

	@Test
	internal func aSiteWithNothingSavedListsNothing() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		#expect(try await session.logins(site: "nothing.test") == [])
		await #expect(throws: PasswordsHelperFailure.noResults) {
			_ = try await session.password(site: "nothing.test", username: "ada")
		}
		#expect(await session.state == .paired)
	}

	@Test
	internal func aWrongCodeEndsThePairingAndANewOneWorks() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = helper.session()

		try await session.beginPairing()
		await #expect(throws: PasswordsHelperFailure.wrongCode) {
			try await session.finishPairing(code: "654321")
		}
		#expect(await session.state == .notPaired)

		try await session.beginPairing()
		try await session.finishPairing(code: "123456")
		#expect(await session.state == .paired)
	}

	@Test
	internal func aCodeThatIsNotSixDigitsIsNeverSent() async throws {
		let helper: FakePasswordsHelper = .init()
		let session: PasswordsHelperSession = helper.session()
		try await session.beginPairing()

		for code in ["12345", "1234567", "12a456", ""] {
			await #expect(throws: PasswordsHelperFailure.wrongCode) {
				try await session.finishPairing(code: code)
			}
		}
		#expect(helper.requests.count == 1)
		#expect(await session.state == .waitingForCode)
	}

	@Test
	internal func nothingIsAskedBeforePairing() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = helper.session()

		await #expect(throws: PasswordsHelperFailure.notPaired) {
			_ = try await session.logins(site: "example.com")
		}
		await #expect(throws: PasswordsHelperFailure.notPaired) {
			try await session.finishPairing(code: "123456")
		}
		#expect(helper.requests.isEmpty)
	}

	@Test
	internal func aHelperThatQuitTakesThePairingWithIt() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		helper.exitOnNextRequest()
		await #expect(throws: PasswordsHelperFailure.helperExited) {
			_ = try await session.logins(site: "example.com")
		}
		#expect(await session.state == .notPaired)
	}

	@Test
	internal func aHelperThatForgotTheSessionWantsANewPairing() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		helper.answerNextSearch(with: .invalidSession)
		await #expect(throws: PasswordsHelperFailure.notPaired) {
			_ = try await session.logins(site: "example.com")
		}
		#expect(await session.state == .notPaired)
	}

	@Test
	internal func aDeclinedPromptKeepsThePairing() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		helper.answerNextSearch(with: .genericError)
		await #expect(throws: PasswordsHelperFailure.declined) {
			_ = try await session.password(site: "example.com", username: "ada")
		}
		#expect(await session.state == .paired)
	}

	@Test
	internal func disconnectingForgetsThePairingAndStopsTheHelper() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let session: PasswordsHelperSession = try await Self.paired(helper)

		await session.disconnect()
		#expect(await session.state == .notPaired)
		#expect(helper.stopCount == 1)
	}

	@Test
	internal func failuresNameTheHelpersReasons() {
		#expect(PasswordsHelperSession.failure(for: PasswordsError.helperMissing) == .helperMissing)
		#expect(PasswordsHelperSession.failure(for: PasswordsError.helperBlockedByLaunchConstraint) == .launchRefused)
		#expect(PasswordsHelperSession.failure(for: PasswordsError.helperDiedAtStartup("exit status 1")) == .helperExited)
		#expect(PasswordsHelperSession.failure(for: PasswordsError.timeout(.seconds(30))) == .timedOut)
		#expect(PasswordsHelperSession.failure(for: PasswordsError.status(.noResults)) == .noResults)
		#expect(PasswordsHelperSession.failure(for: CocoaError(.fileNoSuchFile)) == .unexpectedReply)
	}

	@Test
	internal func aPasswordNeverShowsInDescriptionsOrDumps() {
		let secret: PasswordsHelperSecret = .init(username: "ada", password: "fake-password-1")

		var dumped: String = ""
		dump(secret, to: &dumped)
		for text in [String(describing: secret), String(reflecting: secret), "\(secret)", dumped] {
			#expect(!text.contains("fake-password-1"))
			#expect(!text.contains("ada"))
		}
	}

	@Test
	internal func theClientRunsOverTheSession() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let client: PasswordsHelperClient = .init(session: helper.session())

		try await client.beginPairing()
		try await client.finishPairing("123456")
		#expect(await client.state() == .paired)
		#expect(try await client.logins("other.test") == [.init(username: "linus", site: "other.test")])
	}

	/// Pairing takes seconds in a Debug build: the key exchange and the helper's replies run on the
	/// session's executor, even when the app asks from the main actor.
	@MainActor
	@Test
	internal func pairingNeverRunsOnTheMainThread() async throws {
		let helper: FakePasswordsHelper = .init(accounts: Self.accounts)
		let fake: PasswordsHelperTransport = helper.transport
		final class Threads: Sendable {
			let onMain: Mutex<[Bool]> = .init([])
		}
		let threads: Threads = .init()
		let transport: PasswordsHelperTransport = .init(
			send: { request, timeout in
				threads.onMain.withLock { $0.append(pthread_main_np() != 0) }
				return try await fake.send(request, timeout)
			},
			post: fake.post,
			stop: fake.stop
		)
		// Its diagnostics stay out of the unified log, where a fake's lines read as the real helper's.
		let client: PasswordsHelperClient = .init(session: PasswordsHelperSession(transport: transport, diagnose: { _ in }))

		try await client.beginPairing()
		try await client.finishPairing(helper.code)
		#expect(await client.state() == .paired)
		#expect(threads.onMain.withLock { $0 } == [false, false])
	}

	private static func paired(_ helper: FakePasswordsHelper) async throws -> PasswordsHelperSession {
		let session: PasswordsHelperSession = helper.session()
		try await session.beginPairing()
		try await session.finishPairing(code: helper.code)
		return session
	}
}
