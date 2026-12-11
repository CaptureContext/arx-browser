import Foundation
import Security
import _ApplePasswordsHelper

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

	internal init(
		transport: PasswordsHelperTransport,
		generatePassword: @escaping @Sendable () -> String? = PasswordsHelperSession.publicStrongPassword
	) {
		self.transport = transport
		self.generatePassword = generatePassword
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
			let payload: DecryptedPayload = try await secureRequest { session in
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
			let payload: DecryptedPayload = try await secureRequest { session in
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
			let reply: HelperResponse = try await transport.send(HelperMessages.getCapabilities())
			let parsed: HelperCapabilities = Self.capabilities(in: reply)
			let capabilities: PasswordsHelperCapabilities = .init(
				oneTimeCodes: parsed.canFillOneTimeCodes ?? false,
				strongPasswords: parsed.supportsAutomaticStrongPasswords ?? false,
				savesWithoutUsername: parsed.canSaveAccountWithEmptyUserName ?? false
			)
			knownCapabilities = capabilities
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
	/// says it makes them; otherwise one in the same format from Security's public generator
	/// (`SecCreateSharedWebCredentialPassword`), which ignores rules.
	internal func strongPassword(
		site: String,
		rules: PasswordsHelperPasswordRules
	) async throws(PasswordsHelperFailure) -> PasswordsHelperGeneratedPassword {
		var capable: Bool = false
		if session != nil {
			capable = (try? await capabilities())?.strongPasswords ?? false
		}
		if capable {
			do {
				let payload: DecryptedPayload = try await secureRequest { session in
					try HelperMessages.strongPasswordSuggestions(
						session: session,
						url: site,
						passwordRules: rules.passwordRules,
						minLength: rules.minLength,
						maxLength: rules.maxLength
					)
				}
				try payload.ensureSuccess()
				if let first = payload.strongPasswords.first {
					return PasswordsHelperGeneratedPassword(password: first, fromHelper: true)
				}
			} catch {
				// Pairing that ended is forgotten; anything else falls back to the public generator.
				let failure: PasswordsHelperFailure = forget(after: error)
				if failure == .helperExited || failure == .notPaired { knownCapabilities = nil }
			}
		}
		guard let generated = generatePassword() else { throw .unexpectedReply }
		return PasswordsHelperGeneratedPassword(password: generated, fromHelper: false)
	}

	/// Tells the helper a suggested password was filled, so it's kept among the generated passwords
	/// until the account is saved.
	internal func didFillGeneratedPassword(
		site: String,
		password: String
	) async throws(PasswordsHelperFailure) {
		do {
			let payload: DecryptedPayload = try await secureRequest { session in
				try HelperMessages.didFillGeneratedPassword(session: session, url: site, password: password)
			}
			try payload.ensureSuccess()
		} catch {
			throw forget(after: error)
		}
	}

	// MARK: - Saving

	/// Offers to save an account in Apple Passwords. The helper asks the person itself (its own
	/// Save Password alert); nothing is saved without their answer there.
	internal func save(
		site: String,
		username: String,
		password: String
	) async throws(PasswordsHelperFailure) {
		do {
			let payload: DecryptedPayload = try await secureRequest { session in
				try HelperMessages.newAccount(session: session, url: site, loginName: username, password: password)
			}
			try payload.ensureSuccess()
		} catch {
			throw forget(after: error)
		}
	}

	// MARK: - One-time codes

	/// The verification codes on offer for `site`, without the codes: Apple Passwords' own, and the
	/// recent ones macOS found in Messages and Mail.
	internal func oneTimeCodes(site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperOneTimeCode] {
		do {
			let payload: DecryptedPayload = try await secureRequest { session in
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
			let payload: DecryptedPayload = try await secureRequest { session in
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

	/// Tells the helper a code was filled, so a Messages or Mail code counts as used.
	internal func didFillOneTimeCode(
		site: String,
		id: String?
	) async throws(PasswordsHelperFailure) {
		do {
			let payload: DecryptedPayload = try await secureRequest { session in
				try HelperMessages.didFillOneTimeCode(session: session, frameURLs: [Self.frameURL(for: site)], guid: id)
			}
			try payload.ensureSuccess()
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
		transport.stop()
	}

	// MARK: - Protocol

	private func requestChallenge() async throws {
		session = nil
		handshake = nil

		var candidate: SRPSession = .init(encoding: .base64)
		let reply: HelperResponse = try await transport.send(
			HelperMessages.requestChallenge(session: candidate, browser: Self.browserName)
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
		let reply: HelperResponse = try await transport.send(
			HelperMessages.verifyChallenge(session: candidate, m: m, browser: Self.browserName)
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
		_ request: (SRPSession) throws -> HelperRequest
	) async throws -> DecryptedPayload {
		guard let session, session.hasSharedKey else { throw PasswordsHelperFailure.notPaired }

		let reply: HelperResponse = try await transport.send(try request(session))
		let message: SecureMessageBody = try reply.secureMessage()
		guard message.tid == session.username else { throw PasswordsHelperFailure.unexpectedReply }

		let plaintext: Data = try session.open(try session.decode(message.sdata))
		return try DecryptedPayload.parse(plaintext)
	}

	/// The failure to report for `error`, forgetting what it ended: a helper that quit takes the
	/// pairing with it, and one that no longer knows the session wants a new pairing.
	private func forget(after error: any Error) -> PasswordsHelperFailure {
		let failure: PasswordsHelperFailure = Self.failure(for: error)
		switch failure {
		case .helperExited, .launchRefused, .helperMissing, .notPaired:
			handshake = nil
			session = nil
			if failure != .notPaired { knownCapabilities = nil }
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
