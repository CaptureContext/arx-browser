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
		disconnect: @escaping @Sendable () async -> Void
	) {
		self.state = state
		self.beginPairing = beginPairing
		self.finishPairing = finishPairing
		self.logins = logins
		self.password = password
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
