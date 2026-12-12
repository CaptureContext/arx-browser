import Foundation
import _ApplePasswordsHelper
import _Dependencies

/// Saved logins from Apple Passwords, read through Apple's Passwords helper (DEV-1487).
///
/// An experiment, compiled only with `ARX_APW_EXPERIMENT=1`. `PasswordManagerBrowserExtensionHelper` is the native host behind
/// Apple's iCloud Passwords extension, and its launch constraint accepts a parent that holds the
/// browser entitlement Arx has for passkeys. Arx starts it as its own child, pairs with the six-digit
/// code macOS shows, and asks it for the current site's logins. Its protocol is an observed detail,
/// not a public API.
///
/// Nothing the helper returns is logged, kept on disk or sent anywhere. The session key lives in this
/// process only, so every launch of Arx pairs again.
public struct PasswordsHelperClient: Sendable {
	/// Where pairing stands.
	public var state: @Sendable () async -> PasswordsHelperState

	/// Starts the helper if it isn't running and asks it to pair. macOS then shows a six-digit code.
	public var beginPairing: @Sendable () async throws(PasswordsHelperFailure) -> Void

	/// Finishes pairing with the code macOS showed.
	public var finishPairing: @Sendable (_ code: String) async throws(PasswordsHelperFailure) -> Void

	/// The accounts saved for a site, without their passwords: the helper's metadata-only search.
	public var logins: @Sendable (_ site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperLogin]

	/// One account's password, to fill it at once. macOS may ask for Touch ID or the login password
	/// first.
	public var password: @Sendable (
		_ site: String,
		_ username: String
	) async throws(PasswordsHelperFailure) -> PasswordsHelperSecret

	/// What the helper says it can do (DEV-1496). Needs no pairing.
	public var capabilities: @Sendable () async throws(PasswordsHelperFailure) -> PasswordsHelperCapabilities

	/// A strong password for a new-password field of a site (DEV-1496): the helper's, following the
	/// page's rules, where it makes them; otherwise one in the same format from Security's generator.
	public var strongPassword: @Sendable (
		_ site: String,
		_ rules: PasswordsHelperPasswordRules
	) async throws(PasswordsHelperFailure) -> PasswordsHelperGeneratedPassword

	/// Reports a suggested password filled into a site's form. Returns once it's sent: the helper's
	/// answer isn't awaited (DEV-1532).
	public var didFillGeneratedPassword: @Sendable (_ site: String, _ password: String) async throws(PasswordsHelperFailure) -> Void

	/// Offers to save an account in Apple Passwords, or its changed password; the helper asks the
	/// person in its own alert. Returns once it's sent (DEV-1524). `site` is the host, with the port
	/// when there is one.
	public var save: @Sendable (
		_ site: String,
		_ username: String,
		_ password: String
	) async throws(PasswordsHelperFailure) -> Void

	/// The verification codes on offer for a site, without the codes (DEV-1494).
	public var oneTimeCodes: @Sendable (_ site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperOneTimeCode]

	/// One offered item's current code, to fill it at once. macOS may ask for Touch ID first.
	public var oneTimeCode: @Sendable (
		_ site: String,
		_ item: PasswordsHelperOneTimeCode
	) async throws(PasswordsHelperFailure) -> PasswordsHelperCode

	/// Reports a code filled, so one from Messages or Mail counts as used. A code without an id, from
	/// Apple Passwords, isn't reported.
	public var didFillOneTimeCode: @Sendable (_ site: String, _ id: String?) async throws(PasswordsHelperFailure) -> Void

	/// Forgets the session and stops the helper.
	public var disconnect: @Sendable () async -> Void

	public init(
		state: @escaping @Sendable () async -> PasswordsHelperState,
		beginPairing: @escaping @Sendable () async throws(PasswordsHelperFailure) -> Void,
		finishPairing: @escaping @Sendable (_ code: String) async throws(PasswordsHelperFailure) -> Void,
		logins: @escaping @Sendable (_ site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperLogin],
		password: @escaping @Sendable (
			_ site: String,
			_ username: String
		) async throws(PasswordsHelperFailure) -> PasswordsHelperSecret,
		capabilities: @escaping @Sendable () async throws(PasswordsHelperFailure) -> PasswordsHelperCapabilities = {
			PasswordsHelperCapabilities()
		},
		strongPassword: @escaping @Sendable (
			_ site: String,
			_ rules: PasswordsHelperPasswordRules
		) async throws(PasswordsHelperFailure) -> PasswordsHelperGeneratedPassword = { _, _ async throws(PasswordsHelperFailure) in
			throw .unexpectedReply
		},
		didFillGeneratedPassword: @escaping @Sendable (_ site: String, _ password: String) async throws(PasswordsHelperFailure) -> Void = { _, _ in },
		save: @escaping @Sendable (
			_ site: String,
			_ username: String,
			_ password: String
		) async throws(PasswordsHelperFailure) -> Void = { _, _, _ async throws(PasswordsHelperFailure) in
			throw .unexpectedReply
		},
		oneTimeCodes: @escaping @Sendable (_ site: String) async throws(PasswordsHelperFailure) -> [PasswordsHelperOneTimeCode] = { _ in [] },
		oneTimeCode: @escaping @Sendable (
			_ site: String,
			_ item: PasswordsHelperOneTimeCode
		) async throws(PasswordsHelperFailure) -> PasswordsHelperCode = { _, _ async throws(PasswordsHelperFailure) in
			throw .noResults
		},
		didFillOneTimeCode: @escaping @Sendable (_ site: String, _ id: String?) async throws(PasswordsHelperFailure) -> Void = { _, _ in },
		disconnect: @escaping @Sendable () async -> Void
	) {
		self.state = state
		self.beginPairing = beginPairing
		self.finishPairing = finishPairing
		self.logins = logins
		self.password = password
		self.capabilities = capabilities
		self.strongPassword = strongPassword
		self.didFillGeneratedPassword = didFillGeneratedPassword
		self.save = save
		self.oneTimeCodes = oneTimeCodes
		self.oneTimeCode = oneTimeCode
		self.didFillOneTimeCode = didFillOneTimeCode
		self.disconnect = disconnect
	}

	/// A client over one helper session.
	internal init(session: PasswordsHelperSession) {
		self.init(
			state: { await session.state },
			beginPairing: { () async throws(PasswordsHelperFailure) in
				try await session.beginPairing()
			},
			finishPairing: { code async throws(PasswordsHelperFailure) in
				try await session.finishPairing(code: code)
			},
			logins: { site async throws(PasswordsHelperFailure) in
				try await session.logins(site: site)
			},
			password: { site, username async throws(PasswordsHelperFailure) in
				try await session.password(site: site, username: username)
			},
			capabilities: { () async throws(PasswordsHelperFailure) in
				try await session.capabilities()
			},
			strongPassword: { site, rules async throws(PasswordsHelperFailure) in
				try await session.strongPassword(site: site, rules: rules)
			},
			didFillGeneratedPassword: { site, password async throws(PasswordsHelperFailure) in
				try await session.didFillGeneratedPassword(site: site, password: password)
			},
			save: { site, username, password async throws(PasswordsHelperFailure) in
				try await session.save(site: site, username: username, password: password)
			},
			oneTimeCodes: { site async throws(PasswordsHelperFailure) in
				try await session.oneTimeCodes(site: site)
			},
			oneTimeCode: { site, item async throws(PasswordsHelperFailure) in
				try await session.oneTimeCode(site: site, for: item)
			},
			didFillOneTimeCode: { site, id async throws(PasswordsHelperFailure) in
				try await session.didFillOneTimeCode(site: site, id: id)
			},
			disconnect: { await session.disconnect() }
		)
	}
}

// MARK: - Models

public enum PasswordsHelperState: Equatable, Sendable {
	case notPaired

	/// macOS shows a code; ``PasswordsHelperClient/finishPairing`` takes it.
	case waitingForCode
	case paired
}

/// An account saved in Apple Passwords, by name only.
public struct PasswordsHelperLogin: Equatable, Hashable, Sendable {
	public var username: String
	public var site: String

	public init(
		username: String,
		site: String
	) {
		self.username = username
		self.site = site
	}
}

/// An account and its password. Its descriptions and mirror never show the password, so printing,
/// dumping or logging one by mistake doesn't reveal it.
public struct PasswordsHelperSecret: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
	CustomReflectable
{
	public var username: String
	public var password: String

	public init(
		username: String,
		password: String
	) {
		self.username = username
		self.password = password
	}

	public var description: String { "PasswordsHelperSecret(<redacted>)" }
	public var debugDescription: String { description }
	public var customMirror: Mirror { Mirror(self, children: []) }
}

/// What the helper says it can do (its Hello reply, DEV-1496). Anything it doesn't say is off, so an
/// older or newer macOS turns features off rather than failing.
public struct PasswordsHelperCapabilities: Equatable, Sendable {
	/// It offers verification codes (DEV-1494).
	public var oneTimeCodes: Bool

	/// It suggests strong passwords to a page's rules.
	public var strongPasswords: Bool

	/// It saves an account that has no user name.
	public var savesWithoutUsername: Bool

	public init(
		oneTimeCodes: Bool = false,
		strongPasswords: Bool = false,
		savesWithoutUsername: Bool = false
	) {
		self.oneTimeCodes = oneTimeCodes
		self.strongPasswords = strongPasswords
		self.savesWithoutUsername = savesWithoutUsername
	}
}

/// What a new-password field asks of a password: its `passwordrules`, `minlength` and `maxlength`.
public struct PasswordsHelperPasswordRules: Equatable, Sendable {
	public var passwordRules: String?
	public var minLength: Int?
	public var maxLength: Int?

	public init(
		passwordRules: String? = nil,
		minLength: Int? = nil,
		maxLength: Int? = nil
	) {
		self.passwordRules = passwordRules
		self.minLength = minLength
		self.maxLength = maxLength
	}
}

/// A suggested strong password. Its descriptions and mirror never show it.
public struct PasswordsHelperGeneratedPassword: Equatable, Sendable, CustomStringConvertible,
	CustomDebugStringConvertible, CustomReflectable
{
	public var password: String

	/// The helper made it, to the page's rules; otherwise Security's generator did.
	public var fromHelper: Bool

	/// Why Security's generator made it, for the log; nil when the helper did.
	public var fallback: Fallback?

	/// Why a strong password didn't come from the helper (DEV-1532). Reasons only: never the
	/// password or anything else the helper holds.
	public enum Fallback: Equatable, Sendable, CustomStringConvertible {
		/// Arx isn't paired with the helper.
		case notPaired

		/// The helper doesn't say it makes them.
		case notOffered

		/// It didn't answer before the fill's deadline.
		case deadline

		/// It didn't make one when asked earlier in this run, so it wasn't asked again.
		case helperDidntBefore

		/// It answered with this status.
		case status(Int64)

		/// It answered without a password, with these keys.
		case noPassword(keys: [String])

		/// The request failed.
		case failed(PasswordsHelperFailure)

		public var description: String {
			switch self {
			case .notPaired: "not paired"
			case .notOffered: "the helper doesn't offer them"
			case .deadline: "no answer before the deadline"
			case .helperDidntBefore: "the helper didn't make one earlier"
			case let .status(code): "status \(code)"
			case let .noPassword(keys): "no password in the reply (keys: \(keys.joined(separator: ", ")))"
			case let .failed(failure): "failed (\(failure))"
			}
		}
	}

	public init(
		password: String,
		fromHelper: Bool,
		fallback: Fallback? = nil
	) {
		self.password = password
		self.fromHelper = fromHelper
		self.fallback = fallback
	}

	public var description: String { "PasswordsHelperGeneratedPassword(<redacted>)" }
	public var debugDescription: String { description }
	public var customMirror: Mirror { Mirror(self, children: []) }
}

/// A verification code on offer for a site, without the code (DEV-1494).
public struct PasswordsHelperOneTimeCode: Equatable, Hashable, Sendable {
	public enum Source: Equatable, Hashable, Sendable {
		/// A verification code saved with a login in the Passwords app.
		case passwords

		/// A code that arrived in Messages.
		case messages

		/// A code that arrived in Mail.
		case mail
		case other

		internal init(_ source: String?) {
			switch source?.lowercased() {
			case nil, "", "passwords", "totp", "keychain": self = .passwords
			case let value? where value.contains("message") || value.contains("sms"): self = .messages
			case let value? where value.contains("mail"): self = .mail
			default: self = .other
			}
		}
	}

	/// The login a Passwords code belongs to; may be empty for a Messages or Mail code.
	public var username: String
	public var site: String
	public var source: Source

	/// The helper's id for a code macOS received, used to report it filled.
	public var id: String?

	public init(
		username: String,
		site: String,
		source: Source,
		id: String? = nil
	) {
		self.username = username
		self.site = site
		self.source = source
		self.id = id
	}
}

/// A current verification code, to fill at once. Its descriptions and mirror never show it.
public struct PasswordsHelperCode: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
	CustomReflectable
{
	public var code: String
	public var id: String?

	public init(
		code: String,
		id: String? = nil
	) {
		self.code = code
		self.id = id
	}

	public var description: String { "PasswordsHelperCode(<redacted>)" }
	public var debugDescription: String { description }
	public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Why the helper didn't answer. None carries anything Apple Passwords holds.
public enum PasswordsHelperFailure: Error, Equatable, Sendable {
	/// No native messaging manifest names the helper: iCloud Passwords isn't set up on this Mac.
	case helperMissing

	/// macOS ended the helper as it started: its launch constraint refused Arx as its parent, as it
	/// does for an unsigned build or one without the browser entitlement.
	case launchRefused

	/// The helper quit; the session went with it.
	case helperExited

	/// The code didn't match the one macOS showed.
	case wrongCode

	/// Not paired, or the helper forgot the pairing.
	case notPaired

	/// The person declined, or macOS couldn't verify them.
	case declined

	/// The helper found nothing for the site.
	case noResults
	case timedOut

	/// The helper answered in a way Arx doesn't understand.
	case unexpectedReply
}

// MARK: - Dependency

extension PasswordsHelperClient: DependencyKey {
	public static var liveValue: Self {
		.init(session: PasswordsHelperSession(transport: .live()))
	}

	public static var testValue: Self {
		.init(
			state: unimplemented("PasswordsHelperClient.state", placeholder: .notPaired),
			beginPairing: { () async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.beginPairing")
				throw .unexpectedReply
			},
			finishPairing: { _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.finishPairing")
				throw .unexpectedReply
			},
			logins: { _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.logins")
				return []
			},
			password: { _, _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.password")
				throw .unexpectedReply
			},
			capabilities: { () async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.capabilities")
				return PasswordsHelperCapabilities()
			},
			strongPassword: { _, _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.strongPassword")
				throw .unexpectedReply
			},
			didFillGeneratedPassword: { _, _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.didFillGeneratedPassword")
			},
			save: { _, _, _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.save")
				throw .unexpectedReply
			},
			oneTimeCodes: { _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.oneTimeCodes")
				return []
			},
			oneTimeCode: { _, _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.oneTimeCode")
				throw .noResults
			},
			didFillOneTimeCode: { _, _ async throws(PasswordsHelperFailure) in
				reportIssue("Unimplemented: PasswordsHelperClient.didFillOneTimeCode")
			},
			disconnect: unimplemented("PasswordsHelperClient.disconnect")
		)
	}
}

extension DependencyValues {
	public var passwordsHelper: PasswordsHelperClient {
		get { self[PasswordsHelperClient.self] }
		set { self[PasswordsHelperClient.self] = newValue }
	}
}
