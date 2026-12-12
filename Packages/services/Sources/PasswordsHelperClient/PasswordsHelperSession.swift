import Foundation
import OSLog
import Security
import Synchronization
import _ApplePasswordsHelper

/// DEV-1532 diagnostics, in experiment builds only (this module is one): one line per helper
/// request with its command, `ACT`, how long it took, and the reply's `cmd`, status and key names.
/// Never a value: no URL, account, password or code.
/// `/usr/bin/log show --predicate 'subsystem == "dev.capturecontext.arx" AND category == "ApplePasswords"'`
internal let helperLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "ApplePasswords")

/// One pairing with the helper, held in memory only (DEV-1487).
///
/// It follows `PasswordsClient` in swift-keychain-tools step for step, but over a transport Arx owns
/// instead of the package's Unix socket relay, which keeps its session key in a file.
internal actor PasswordsHelperSession {
	/// What the helper is told the browser is called (`HSTBRSR`). Arx says who it is; it never borrows
	/// another browser's name.
	internal static let browserName: String = "Arx"

	private let transport: PasswordsHelperTransport

	/// A pairing that waits for the code macOS shows.
	private var handshake: SRPSession?

	/// A finished pairing.
	private var session: SRPSession?

	/// The helper's capabilities, while it runs.
	private var knownCapabilities: PasswordsHelperCapabilities?

	/// Makes a password when the helper doesn't; Security's public generator outside tests.
	private let generatePassword: @Sendable () -> String?

	/// How long each kind of request waits.
	private let timing: Timing

	/// Where the diagnostics go; the unified log outside tests.
	private let diagnose: @Sendable (String) -> Void

	/// Whether the helper made a strong password when asked, while it runs: once it doesn't, fills
	/// stop asking it and use Security's generator at once (DEV-1532).
	private var helperMakesPasswords: Bool?

	/// How long requests wait for the helper (DEV-1532).
	internal struct Timing: Sendable {
		/// Pairing, searches and anything macOS may ask Touch ID for first.
		internal var request: Duration = .seconds(30)

		/// Capabilities and strong password suggestions: the helper answers them at once or not at all.
		internal var quick: Duration = .seconds(3)

		/// How long a fill waits for the helper's own strong password before it uses Security's.
		internal var strongPasswordDeadline: Duration = .milliseconds(700)

		internal init(
			request: Duration = .seconds(30),
			quick: Duration = .seconds(3),
			strongPasswordDeadline: Duration = .milliseconds(700)
		) {
			self.request = request
			self.quick = quick
			self.strongPasswordDeadline = strongPasswordDeadline
		}
	}

	internal init(
		transport: PasswordsHelperTransport,
		timing: Timing = Timing(),
		diagnose: @escaping @Sendable (String) -> Void = PasswordsHelperSession.log,
		generatePassword: @escaping @Sendable () -> String? = PasswordsHelperSession.publicStrongPassword
	) {
		self.transport = transport
		self.timing = timing
		self.diagnose = diagnose
		self.generatePassword = generatePassword
	}

	internal static let log: @Sendable (String) -> Void = { line in
		helperLog.notice("\(line, privacy: .public)")
	}

	/// `xxxxxx-xxxxxx-xxxxxx`-style passwords, as Safari suggests them.
	internal static let publicStrongPassword: @Sendable () -> String? = {
		SecCreateSharedWebCredentialPassword() as String?
	}

	internal var state: PasswordsHelperState {
		if session != nil { return .paired }
		if handshake != nil { return .waitingForCode }
		return .notPaired
	}

	// MARK: - Pairing

	internal func beginPairing() async throws(PasswordsHelperFailure) {
		do {
			try await requestChallenge()
		} catch {
			throw forget(after: error)
		}
	}

	internal func finishPairing(code: String) async throws(PasswordsHelperFailure) {
		let digits: String = code.filter { !$0.isWhitespace }
		guard digits.count == 6, digits.allSatisfy(\.isASCIIDigit) else {
			throw .wrongCode
		}
		do {
			try await verifyChallenge(code: digits)
		} catch {
			throw forget(after: error)
		}
	}

	// MARK: - Logins

	internal func logins(site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperLogin] {
		do {
			let payload: DecryptedPayload = try await secureRequest(act: .ghostSearch) { session in
				try HelperMessages.loginNames(session: session, url: site)
			}
			if payload.status == .noResults { return [] }
			try payload.ensureSuccess()

			var seen: Set<PasswordsHelperLogin> = []
			return payload.passwords.compactMap { record in
				guard !record.username.isEmpty else { return nil }
				let login: PasswordsHelperLogin = .init(
					username: record.username,
					site: record.site.isEmpty ? site : record.site
				)
				return seen.insert(login).inserted ? login : nil
			}
		} catch {
			throw forget(after: error)
		}
	}

	internal func password(
		site: String,
		username: String
	) async throws(PasswordsHelperFailure) -> PasswordsHelperSecret {
		do {
			let payload: DecryptedPayload = try await secureRequest(act: .search) { session in
				try HelperMessages.password(session: session, url: site, loginName: username)
			}
			try payload.ensureSuccess()

			let records: [PasswordRecord] = payload.passwords.filter { $0.password != nil }
			guard
				let record = records.first(where: { $0.username == username }) ?? records.first,
				let password = record.password
			else { throw PasswordsHelperFailure.noResults }

			return PasswordsHelperSecret(username: record.username, password: password)
		} catch {
			throw forget(after: error)
		}
	}

	// MARK: - Capabilities

	/// What the helper says it can do. Needs no pairing; asked once per helper run.
	internal func capabilities() async throws(PasswordsHelperFailure) -> PasswordsHelperCapabilities {
		if let known = knownCapabilities { return known }
		do {
			let reply: HelperResponse = try await send(HelperMessages.getCapabilities(), act: nil, timeout: timing.quick)
			if reply.capabilities == nil, reply.payload?["capabilities"] == nil {
				diagnose("helper: Hello reply carries no capabilities, payload keys \(Self.keys(of: reply.payload)); counted as off")
			}
			let parsed: HelperCapabilities = Self.capabilities(in: reply)
			let capabilities: PasswordsHelperCapabilities = .init(
				oneTimeCodes: parsed.canFillOneTimeCodes ?? false,
				strongPasswords: parsed.supportsAutomaticStrongPasswords ?? false,
				savesWithoutUsername: parsed.canSaveAccountWithEmptyUserName ?? false
			)
			knownCapabilities = capabilities
			diagnose(
				"helper: Hello says supportsAutomaticStrongPasswords \(Self.flag(parsed.supportsAutomaticStrongPasswords)), "
					+ "canFillOneTimeCodes \(Self.flag(parsed.canFillOneTimeCodes)), "
					+ "canSaveAccountWithEmptyUserName \(Self.flag(parsed.canSaveAccountWithEmptyUserName)), "
					+ "scanForOTPURI \(Self.flag(parsed.scanForOTPURI))"
			)
			return capabilities
		} catch {
			throw forget(after: error)
		}
	}

	private static func capabilities(in reply: HelperResponse) -> HelperCapabilities {
		if let direct = reply.capabilities { return direct }
		guard let payload = reply.payload else { return HelperCapabilities() }
		let source: JSONValue = payload["capabilities"] ?? payload
		guard
			let data = try? JSONEncoder().encode(source),
			let parsed = try? JSONDecoder().decode(HelperCapabilities.self, from: data)
		else { return HelperCapabilities() }
		return parsed
	}

	// MARK: - Strong passwords

	/// A strong password for a new-password field of `site`: the helper's, to the page's rules, when it
	/// says it makes them and answers within ``Timing/strongPasswordDeadline``; otherwise one in the
	/// same format from Security's public generator (`SecCreateSharedWebCredentialPassword`), which
	/// ignores rules. A fill never waits longer than the deadline, whatever the helper is busy with
	/// (DEV-1532).
	internal func strongPassword(
		site: String,
		rules: PasswordsHelperPasswordRules
	) async throws(PasswordsHelperFailure) -> PasswordsHelperGeneratedPassword {
		var fallback: PasswordsHelperGeneratedPassword.Fallback = .notPaired
		if session != nil {
			if helperMakesPasswords == false {
				fallback = .helperDidntBefore
			} else {
				let asking: Task<StrongPasswordAnswer, Never> = Task { await self.askForStrongPassword(site: site, rules: rules) }
				switch await Self.first(of: asking, within: timing.strongPasswordDeadline) {
				case let .password(password)?:
					return PasswordsHelperGeneratedPassword(password: password, fromHelper: true)
				case let .none(reason)?:
					fallback = reason
				case nil:
					fallback = .deadline
				}
			}
		}
		guard let generated = generatePassword() else { throw .unexpectedReply }
		return PasswordsHelperGeneratedPassword(password: generated, fromHelper: false, fallback: fallback)
	}

	/// What asking the helper for a strong password came to.
	private enum StrongPasswordAnswer: Sendable {
		case password(String)
		case none(PasswordsHelperGeneratedPassword.Fallback)
	}

	/// Asks the helper once, and remembers whether it made one, so later fills don't ask in vain.
	private func askForStrongPassword(
		site: String,
		rules: PasswordsHelperPasswordRules
	) async -> StrongPasswordAnswer {
		// A Hello that fails doesn't keep the helper from being asked: 20 still has the short deadline,
		// and only its own failure falls back (DEV-1532). A Hello that says no is believed.
		let capable: Bool
		do {
			capable = try await capabilities().strongPasswords
		} catch {
			diagnose("strong password: capabilities failed (\(error)), asking the helper anyway")
			capable = true
		}
		guard capable else {
			helperMakesPasswords = false
			return .none(.notOffered)
		}
		do {
			// The helper's reply to 20 is the passwords alone, with no STATUS.
			let payload: DecryptedPayload = try await secureRequest(timeout: timing.quick, requiresStatus: false) { session in
				try HelperMessages.strongPasswordSuggestions(
					session: session,
					url: site,
					passwordRules: rules.passwordRules,
					minLength: rules.minLength,
					maxLength: rules.maxLength
				)
			}
			guard payload.status.isSuccess else {
				helperMakesPasswords = false
				return .none(.status(payload.status.code))
			}
			guard let first = payload.strongPasswords.first else {
				helperMakesPasswords = false
				return .none(.noPassword(keys: payload.raw.objectValue.map { $0.keys.sorted() } ?? []))
			}
			helperMakesPasswords = true
			return .password(first)
		} catch {
			// Pairing that ended is forgotten; anything else falls back to the public generator.
			let failure: PasswordsHelperFailure = forget(after: error)
			if failure == .helperExited || failure == .notPaired {
				knownCapabilities = nil
			} else {
				helperMakesPasswords = false
			}
			return .none(.failed(failure))
		}
	}

	/// `work`'s result, or nil once `deadline` passes first. `work` goes on either way.
	private static func first<Value: Sendable>(
		of work: Task<Value, Never>,
		within deadline: Duration
	) async -> Value? {
		let race: Race<Value> = .init()
		return await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
			race.start(continuation)
			Task { race.finish(await work.value) }
			Task {
				try? await Task.sleep(for: deadline)
				race.finish(nil)
			}
		}
	}

	/// Resumes a continuation once, with whichever result comes first.
	private final class Race<Value: Sendable>: Sendable {
		private let pending: Mutex<CheckedContinuation<Value?, Never>?> = .init(nil)

		func start(_ continuation: CheckedContinuation<Value?, Never>) {
			pending.withLock { $0 = continuation }
		}

		func finish(_ value: Value?) {
			pending.withLock { $0.take() }?.resume(returning: value)
		}
	}

	/// Tells the helper a suggested password was filled, so it's kept among the generated passwords
	/// until the account is saved. Posted without waiting: the helper doesn't answer it (DEV-1532).
	internal func didFillGeneratedPassword(
		site: String,
		password: String
	) async throws(PasswordsHelperFailure) {
		do {
			try await securePost(act: .addNew) { session in
				try HelperMessages.didFillGeneratedPassword(session: session, url: site, password: password)
			}
		} catch {
			throw forget(after: error)
		}
	}

	// MARK: - Saving

	/// Offers to save an account in Apple Passwords, or its changed password (DEV-1524). The helper asks
	/// the person itself, in its own "Save Password?" or "Update Password" alert; nothing is saved
	/// without their answer there. Posted: the helper answers only once the person has, and Arx waits
	/// for nothing. `site` is the host, with the port when the page has one, as Apple's extension
	/// sends it.
	internal func save(
		site: String,
		username: String,
		password: String
	) async throws(PasswordsHelperFailure) {
		do {
			try await securePost(act: .maybeAdd) { session in
				try HelperMessages.maybeAddAccount(session: session, url: site, loginName: username, password: password)
			}
		} catch {
			throw forget(after: error)
		}
	}

	// MARK: - One-time codes

	/// The verification codes on offer for `site`, without the codes: Apple Passwords' own, and the
	/// recent ones macOS found in Messages and Mail.
	internal func oneTimeCodes(site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperOneTimeCode] {
		do {
			let payload: DecryptedPayload = try await secureRequest(act: .ghostSearch) { session in
				try HelperMessages.oneTimeCodes(session: session, frameURLs: [Self.frameURL(for: site)], revealing: false)
			}
			if payload.status == .noResults { return [] }
			try payload.ensureSuccess()
			var seen: Set<PasswordsHelperOneTimeCode> = []
			return payload.oneTimeCodes.compactMap { record in
				let item: PasswordsHelperOneTimeCode = .init(
					username: record.username,
					site: record.domain.isEmpty ? site : record.domain,
					source: .init(record.source),
					id: record.guid
				)
				return seen.insert(item).inserted ? item : nil
			}
		} catch {
			throw forget(after: error)
		}
	}

	/// The current code for one offered item, to fill it at once. macOS may ask for Touch ID first.
	internal func oneTimeCode(
		site: String,
		for item: PasswordsHelperOneTimeCode
	) async throws(PasswordsHelperFailure) -> PasswordsHelperCode {
		do {
			let payload: DecryptedPayload = try await secureRequest(act: .search) { session in
				try HelperMessages.oneTimeCodes(session: session, frameURLs: [Self.frameURL(for: site)], revealing: true)
			}
			try payload.ensureSuccess()
			let records: [OTPRecord] = payload.oneTimeCodes.filter { $0.code != nil }
			let record: OTPRecord? =
				records.first(where: { item.id != nil && $0.guid == item.id })
				?? records.first(where: { item.id == nil && $0.username == item.username })
			guard let record, let code = record.code else { throw PasswordsHelperFailure.noResults }
			return PasswordsHelperCode(code: code, id: record.guid)
		} catch {
			throw forget(after: error)
		}
	}

	/// Tells the helper a Messages or Mail code was filled, so it counts as used. Posted without
	/// waiting. A code from Apple Passwords has no id and isn't reported: the helper would take the
	/// report for a request for the code and ask for Touch ID again.
	internal func didFillOneTimeCode(
		site: String,
		id: String?
	) async throws(PasswordsHelperFailure) {
		guard let id else { return }
		do {
			try await securePost(act: .update) { session in
				try HelperMessages.didFillOneTimeCode(session: session, frameURLs: [Self.frameURL(for: site)], guid: id)
			}
		} catch {
			throw forget(after: error)
		}
	}

	/// The helper matches codes by frame URL, not by host.
	private static func frameURL(for site: String) -> String {
		site.contains("://") ? site : "https://\(site)"
	}

	internal func disconnect() {
		handshake = nil
		session = nil
		knownCapabilities = nil
		helperMakesPasswords = nil
		transport.stop()
	}

	// MARK: - Protocol

	private func requestChallenge() async throws {
		session = nil
		handshake = nil

		var candidate: SRPSession = .init(encoding: .base64)
		let reply: HelperResponse = try await send(
			HelperMessages.requestChallenge(session: candidate, browser: Self.browserName),
			act: nil,
			timeout: timing.request
		)
		let hello: ServerPAKE = try reply.handshake()
		guard
			hello.tid == candidate.username,
			(hello.errCode ?? 0) == 0,
			hello.isStage(.serverKeyExchange),
			hello.proto == Int64(SecretSessionVersion.srpWithRFCVerification.rawValue),
			hello.version.map({ $0 == HelperProtocol.version }) ?? true,
			let serverPublic = hello.serverPublic,
			let salt = hello.salt
		else { throw PasswordsHelperFailure.unexpectedReply }

		try candidate.setServerHello(
			serverPublic: PasswordsCrypto.fromBytesBE(try candidate.decode(serverPublic)),
			salt: PasswordsCrypto.fromBytesBE(try candidate.decode(salt))
		)
		handshake = candidate
	}

	private func verifyChallenge(code: String) async throws {
		guard var candidate = handshake else { throw PasswordsHelperFailure.notPaired }

		try candidate.deriveSharedKey(pin: code)
		let m: Data = try candidate.computeM()
		let reply: HelperResponse = try await send(
			HelperMessages.verifyChallenge(session: candidate, m: m, browser: Self.browserName),
			act: nil,
			timeout: timing.request
		)
		let verification: ServerPAKE = try reply.handshake()
		guard verification.tid == candidate.username else { throw PasswordsHelperFailure.unexpectedReply }

		switch verification.errCode {
		case nil, 0: break
		case 1: throw PasswordsHelperFailure.wrongCode
		default: throw PasswordsHelperFailure.unexpectedReply
		}

		guard
			verification.isStage(.serverVerification),
			let hamkText = verification.hamk
		else { throw PasswordsHelperFailure.unexpectedReply }

		// The helper proves it derived the same key; without this anyone on the pipe could pose as it.
		let hamk: Data = try candidate.decode(hamkText)
		let expected: Data = try candidate.computeHAMK(m: m)
		guard PasswordsCrypto.constantTimeEqual(
			PasswordsCrypto.trimLeadingZeros(hamk),
			PasswordsCrypto.trimLeadingZeros(expected)
		) else { throw PasswordsHelperFailure.unexpectedReply }

		handshake = nil
		session = candidate
	}

	private func secureRequest(
		timeout: Duration? = nil,
		act: HelperAction? = nil,
		requiresStatus: Bool = true,
		_ request: (SRPSession) throws -> HelperRequest
	) async throws -> DecryptedPayload {
		guard let session, session.hasSharedKey else { throw PasswordsHelperFailure.notPaired }

		let sent: HelperRequest = try request(session)
		let reply: HelperResponse = try await send(sent, act: act, timeout: timeout ?? timing.request)
		do {
			let message: SecureMessageBody = try reply.secureMessage()
			guard message.tid == session.username else { throw PasswordsHelperFailure.unexpectedReply }

			let plaintext: Data = try session.open(try session.decode(message.sdata))
			let payload: DecryptedPayload = try DecryptedPayload.parse(plaintext, requiresStatus: requiresStatus)
			diagnose("helper: \(HelperCommand.describe(Int64(sent.cmd))) reply status \(payload.status.code), keys \(Self.keys(of: payload.raw))")
			return payload
		} catch {
			diagnose("helper: \(HelperCommand.describe(Int64(sent.cmd))) reply unreadable (\(Self.failure(for: error))), payload keys \(Self.keys(of: reply.payload))")
			throw error
		}
	}

	/// Sends a sealed request without waiting for its reply.
	private func securePost(
		act: HelperAction? = nil,
		_ request: (SRPSession) throws -> HelperRequest
	) async throws {
		guard let session, session.hasSharedKey else { throw PasswordsHelperFailure.notPaired }
		let sent: HelperRequest = try request(session)
		do {
			try await transport.post(sent)
			diagnose("helper: posted \(HelperCommand.describe(Int64(sent.cmd))), ACT \(Self.name(act)), no reply awaited")
		} catch {
			diagnose("helper: posting \(HelperCommand.describe(Int64(sent.cmd))) failed (\(Self.failure(for: error)))")
			throw error
		}
	}

	/// Sends a request and logs how it went: command, `ACT`, time, and the reply's `cmd`.
	private func send(
		_ request: HelperRequest,
		act: HelperAction?,
		timeout: Duration
	) async throws -> HelperResponse {
		let started: ContinuousClock.Instant = .now
		let name: String = HelperCommand.describe(Int64(request.cmd))
		do {
			let reply: HelperResponse = try await transport.send(request, timeout)
			diagnose("helper: \(name), ACT \(Self.name(act)), answered as cmd \(reply.cmd.map(String.init) ?? "none") in \(Self.milliseconds(since: started)) ms")
			return reply
		} catch let unreadable as PasswordsHelperUnreadableReply {
			diagnose("helper: \(name), ACT \(Self.name(act)), no answer (\(Self.failure(for: unreadable))) after \(Self.milliseconds(since: started)) ms, the reply: \(unreadable.shape)")
			throw unreadable
		} catch {
			diagnose("helper: \(name), ACT \(Self.name(act)), no answer (\(Self.failure(for: error))) after \(Self.milliseconds(since: started)) ms")
			throw error
		}
	}

	private static func name(_ act: HelperAction?) -> String {
		guard let act else { return "none" }
		return "\(act.rawValue)"
	}

	private static func flag(_ value: Bool?) -> String {
		value.map { $0 ? "true" : "false" } ?? "missing"
	}

	/// A JSON object's key names, sorted, for the log: never its values.
	internal static func keys(of value: JSONValue?) -> String {
		guard let object = value?.objectValue else { return "(not an object)" }
		return "[" + object.keys.sorted().joined(separator: ", ") + "]"
	}

	private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
		Int(start.duration(to: .now) / .milliseconds(1))
	}

	/// The failure to report for `error`, forgetting what it ended: a helper that quit takes the
	/// pairing with it, and one that no longer knows the session wants a new pairing.
	private func forget(after error: any Error) -> PasswordsHelperFailure {
		let failure: PasswordsHelperFailure = Self.failure(for: error)
		switch failure {
		case .helperExited, .launchRefused, .helperMissing, .notPaired:
			handshake = nil
			session = nil
			if failure != .notPaired {
				knownCapabilities = nil
				helperMakesPasswords = nil
			}
		case .wrongCode:
			// The helper drops a pairing after a wrong code; asking again starts a new one.
			handshake = nil
		case .declined, .noResults, .timedOut, .unexpectedReply:
			break
		}
		return failure
	}

	internal static func failure(for error: any Error) -> PasswordsHelperFailure {
		if let failure = error as? PasswordsHelperFailure { return failure }
		guard let error = error as? PasswordsError else { return .unexpectedReply }

		switch error {
		case .helperMissing: return .helperMissing
		case .helperBlockedByLaunchConstraint: return .launchRefused
		case .helperExited, .helperDiedAtStartup: return .helperExited
		case .incorrectPin: return .wrongCode
		case .noSession: return .notPaired
		case .timeout: return .timedOut
		case let .status(status):
			switch status {
			case .noResults: return .noResults
			case .invalidSession: return .notPaired

			// Observed from the outside only: a declined Touch ID prompt ends a search this way.
			case .genericError: return .declined
			default: return .unexpectedReply
			}
		default:
			return .unexpectedReply
		}
	}
}

extension Character {
	fileprivate var isASCIIDigit: Bool {
		isASCII && isNumber
	}
}
