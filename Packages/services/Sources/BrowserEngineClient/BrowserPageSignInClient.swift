import BrowserCore
import Foundation
import _Dependencies

/// A server's or proxy's HTTP sign-in challenge (#8): Basic, Digest, or another scheme the
/// network stack offers. The app draws its own sheet and answers it once.
public struct BrowserPageSignIn: Equatable, Sendable {
	/// Names this prompt; the tab's next prompt has another.
	public var token: UInt64

	/// The server's or proxy's `scheme://host[:port]`.
	public var origin: String

	/// That host, as a person reads it.
	public var host: String

	/// The server's own text, unverified; may be empty.
	public var realm: String

	/// `basic`, `digest` or another scheme, lowercased.
	public var scheme: String
	public var isProxy: Bool

	/// False when the credentials would cross an unencrypted connection.
	public var isSecure: Bool

	public init(
		token: UInt64,
		origin: String,
		host: String,
		realm: String = "",
		scheme: String = "basic",
		isProxy: Bool = false,
		isSecure: Bool = true
	) {
		self.token = token
		self.origin = origin
		self.host = host
		self.realm = realm
		self.scheme = scheme
		self.isProxy = isProxy
		self.isSecure = isSecure
	}
}

/// A tab's current sign-in prompt changed, or none is left (`prompt` nil).
public struct BrowserPageSignInEvent: Equatable, Sendable {
	public var tabID: Tab.ID
	public var prompt: BrowserPageSignIn?

	public init(
		tabID: Tab.ID,
		prompt: BrowserPageSignIn?
	) {
		self.tabID = tabID
		self.prompt = prompt
	}
}

/// What a person typed into a sign-in prompt.
public struct BrowserPageSignInCredentials: Equatable, Sendable {
	public var username: String
	public var password: String

	public init(
		username: String,
		password: String
	) {
		self.username = username
		self.password = password
	}
}

/// HTTP sign-in prompts (#8). Unavailable by default: with nobody listening, the engine shows
/// Chromium's own dialog, and an unattended run cancels every challenge before either.
public struct BrowserPageSignInClient: Sendable {
	public var events: @MainActor @Sendable () -> AsyncStream<BrowserPageSignInEvent>

	/// Signs in with the credentials, or cancels with nil, which shows the server's own page.
	/// False when the prompt is gone.
	public var answer: @MainActor @Sendable (Tab.ID, _ token: UInt64, BrowserPageSignInCredentials?) -> Bool

	public init(
		events: @escaping @MainActor @Sendable () -> AsyncStream<BrowserPageSignInEvent> = { .finished },
		answer: @escaping @MainActor @Sendable (Tab.ID, UInt64, BrowserPageSignInCredentials?) -> Bool = { _, _, _ in false }
	) {
		self.events = events
		self.answer = answer
	}
}

extension BrowserPageSignInClient: DependencyKey {
	public static var liveValue: Self { .init() }
	public static var testValue: Self { .init() }
}

extension DependencyValues {
	public var pageSignIns: BrowserPageSignInClient {
		get { self[BrowserPageSignInClient.self] }
		set { self[BrowserPageSignInClient.self] = newValue }
	}
}
