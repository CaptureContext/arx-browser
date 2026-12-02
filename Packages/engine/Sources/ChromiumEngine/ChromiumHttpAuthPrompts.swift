import Foundation

// ABI63 (#8) HTTP sign-in prompts, exported outside the ABI table (`http_auth_bridge.h`).

internal typealias ChromiumHttpAuthPromptHandler = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt64) -> Void
internal typealias ChromiumSetHttpAuthPromptHandlerFunction = @convention(c) (
	ChromiumHttpAuthPromptHandler?,
	UnsafeMutableRawPointer?
) -> Void
internal typealias ChromiumCopyHttpAuthPromptFunction = @convention(c) (UInt64, UnsafeMutablePointer<CChar>?, Int) -> Int
internal typealias ChromiumAnswerHttpAuthPromptFunction = @convention(c) (
	UInt64,
	UInt64,
	UnsafePointer<CChar>?,
	UnsafePointer<CChar>?
) -> Bool

/// The sign-in prompts' exports, all present or none.
internal struct ChromiumHttpAuthPromptFunctions {
	internal var setHandler: ChromiumSetHttpAuthPromptHandlerFunction
	internal var copy: ChromiumCopyHttpAuthPromptFunction
	internal var answer: ChromiumAnswerHttpAuthPromptFunction

	internal init(
		setHandler: ChromiumSetHttpAuthPromptHandlerFunction,
		copy: ChromiumCopyHttpAuthPromptFunction,
		answer: ChromiumAnswerHttpAuthPromptFunction
	) {
		self.setHandler = setHandler
		self.copy = copy
		self.answer = answer
	}

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let setHandler = dlsym(handle, "ArxEngineSetHttpAuthPromptHandler"),
			let copy = dlsym(handle, "ArxEngineCopyHttpAuthPrompt"),
			let answer = dlsym(handle, "ArxEngineAnswerHttpAuthPrompt")
		else { return nil }

		return .init(
			setHandler: unsafeBitCast(setHandler, to: ChromiumSetHttpAuthPromptHandlerFunction.self),
			copy: unsafeBitCast(copy, to: ChromiumCopyHttpAuthPromptFunction.self),
			answer: unsafeBitCast(answer, to: ChromiumAnswerHttpAuthPromptFunction.self)
		)
	}
}

/// A page's HTTP sign-in prompt, as the engine lists it: a server's Basic or Digest challenge,
/// or a proxy's.
public struct ChromiumHttpAuthPrompt: Decodable, Equatable, Sendable {
	public var token: UInt64

	/// The server's or proxy's `scheme://host[:port]`.
	public var origin: String

	/// That host, as a person reads it.
	public var host: String

	/// The server's own text, unverified; may be empty.
	public var realm: String

	/// `basic`, `digest` or another scheme, lowercased.
	public var scheme: String
	public var proxy: Bool

	/// False when the credentials would cross an unencrypted connection.
	public var secure: Bool

	public init(
		token: UInt64,
		origin: String,
		host: String,
		realm: String = "",
		scheme: String = "basic",
		proxy: Bool = false,
		secure: Bool = true
	) {
		self.token = token
		self.origin = origin
		self.host = host
		self.realm = realm
		self.scheme = scheme
		self.proxy = proxy
		self.secure = secure
	}

	private enum CodingKeys: String, CodingKey {
		case token, origin, host, realm, scheme, proxy, secure
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		guard let token = UInt64(try values.decode(String.self, forKey: .token))
		else { throw DecodingError.dataCorruptedError(forKey: .token, in: values, debugDescription: "token") }
		self.token = token
		self.origin = try values.decode(String.self, forKey: .origin)
		self.host = try values.decode(String.self, forKey: .host)
		self.realm = try values.decode(String.self, forKey: .realm)
		self.scheme = try values.decode(String.self, forKey: .scheme)
		self.proxy = try values.decode(Bool.self, forKey: .proxy)
		self.secure = try values.decode(Bool.self, forKey: .secure)
	}
}

@MainActor
private var httpAuthPromptHandlers: [ObjectIdentifier: (ChromiumPage, UInt64) -> Void] = [:]

extension ChromiumRuntime {
	public var supportsHttpAuthPrompts: Bool { optionalExports.httpAuthPrompts != nil }

	/// Hears each page's current sign-in prompt change: its token, or 0 when none is left. Nil
	/// stops, and the engine then cancels what the app showed and gives later prompts to
	/// Chromium's own dialog, as it does before anything observes.
	public func observeHttpAuthPrompts(_ handler: ((ChromiumPage, UInt64) -> Void)?) {
		guard let functions = optionalExports.httpAuthPrompts else { return }
		let key = ObjectIdentifier(self)
		httpAuthPromptHandlers[key] = handler
		guard handler != nil else {
			functions.setHandler(nil, nil)
			return
		}

		functions.setHandler(
			{ context, page, token in
				MainActor.assumeIsolated {
					guard let context else { return }
					let runtime = Unmanaged<ChromiumRuntime>.fromOpaque(context).takeUnretainedValue()
					guard
						let owner = runtime.pages[page],
						let handler = httpAuthPromptHandlers[ObjectIdentifier(runtime)]
					else { return }

					handler(owner, token)
				}
			},
			Unmanaged.passUnretained(self).toOpaque()
		)
	}

	/// The page's current sign-in prompt, or nil.
	public func httpAuthPrompt(on page: ChromiumPage) -> ChromiumHttpAuthPrompt? {
		guard
			state == .running,
			pages[page.identifier] === page,
			let functions = optionalExports.httpAuthPrompts
		else { return nil }

		let length = functions.copy(page.identifier, nil, 0)
		guard length > 0, length < 1 << 20 else { return nil }
		var buffer = [CChar](repeating: 0, count: length + 1)
		let copied = buffer.withUnsafeMutableBufferPointer { functions.copy(page.identifier, $0.baseAddress, $0.count) }
		guard copied == length else { return nil }
		let json = Data(buffer.prefix(length).map { UInt8(bitPattern: $0) })
		return ChromiumReply.decode(ChromiumHttpAuthPrompt.self, from: json)
	}

	/// Signs in to the page's prompt `token` with `credentials`, or cancels with nil, which shows
	/// the server's own page. False for a prompt that's gone.
	@discardableResult
	public func answerHttpAuthPrompt(
		on page: ChromiumPage,
		token: UInt64,
		credentials: (username: String, password: String)?
	) -> Bool {
		guard
			state == .running,
			pages[page.identifier] === page,
			let functions = optionalExports.httpAuthPrompts
		else { return false }

		guard let credentials else {
			return functions.answer(page.identifier, token, nil, nil)
		}
		return credentials.username.withCString { username in
			credentials.password.withCString { password in
				functions.answer(page.identifier, token, username, password)
			}
		}
	}
}
