import Foundation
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

	internal init(transport: PasswordsHelperTransport) {
		self.transport = transport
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

	internal func disconnect() {
		handshake = nil
		session = nil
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
