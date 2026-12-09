import Foundation

/// `void ArxEngineSetSignInProvider(handler, context)` (DEV-1487): main thread. The engine asks the
/// handler, after its own task, for rows for a sign-in field of an ordinary page that the person
/// clicked or typed in, and tells it which of those rows they picked. Outside the ABI table, like
/// the other optional exports: an engine built before it never asks, and autofill shows only
/// Chromium's own suggestions.
internal typealias ChromiumSignInProviderHandler = @convention(c) (
	UnsafeMutableRawPointer?,
	UInt64,
	UInt64,
	UnsafePointer<UInt8>?,
	Int
) -> Void

internal typealias ChromiumSetSignInProviderFunction = @convention(c) (
	ChromiumSignInProviderHandler?,
	UnsafeMutableRawPointer?
) -> Void

/// `bool ArxEngineAnswerSignIn(page, request, json, size)`: the rows for a request.
internal typealias ChromiumAnswerSignInFunction = @convention(c) (
	UInt64,
	UInt64,
	UnsafePointer<UInt8>?,
	Int
) -> Bool

/// `bool ArxEngineFillSignIn(page, request, username, size, password, size)`: fills the picked
/// account through Chromium's own password fill.
internal typealias ChromiumFillSignInFunction = @convention(c) (
	UInt64,
	UInt64,
	UnsafePointer<UInt8>?,
	Int,
	UnsafePointer<UInt8>?,
	Int
) -> Bool

internal let ChromiumSetSignInProviderSymbol: String = "ArxEngineSetSignInProvider"
internal let ChromiumAnswerSignInSymbol: String = "ArxEngineAnswerSignIn"
internal let ChromiumFillSignInSymbol: String = "ArxEngineFillSignIn"

/// The three exports, all or none.
internal struct ChromiumSignInProviderFunctions {
	internal var setProvider: ChromiumSetSignInProviderFunction
	internal var answer: ChromiumAnswerSignInFunction
	internal var fill: ChromiumFillSignInFunction

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let setProvider = dlsym(handle, ChromiumSetSignInProviderSymbol),
			let answer = dlsym(handle, ChromiumAnswerSignInSymbol),
			let fill = dlsym(handle, ChromiumFillSignInSymbol)
		else { return nil }

		return .init(
			setProvider: unsafeBitCast(setProvider, to: ChromiumSetSignInProviderFunction.self),
			answer: unsafeBitCast(answer, to: ChromiumAnswerSignInFunction.self),
			fill: unsafeBitCast(fill, to: ChromiumFillSignInFunction.self)
		)
	}
}

/// What the engine asks the app's sign-in provider. Never a password or a field's value, except
/// what the person typed into an account field.
public enum ChromiumSignInEvent: Equatable, Sendable {
	public enum Field: String, Decodable, Equatable, Sendable {
		case username, password
	}

	/// A sign-in field of the site, by the host of the frame its form is in, was clicked or typed in.
	/// `typed` is what an account field holds; nil for a password field.
	case ask(request: UInt64, site: String, field: Field, typed: String?)

	/// A sign-in form's password field of the site took focus, the page's own focus included. The
	/// engine shows no rows for it; the provider may fill the account picked on the flow's previous
	/// step.
	case focused(request: UInt64, site: String)

	/// The person picked one of the rows answered for the request.
	case picked(request: UInt64, row: UInt32)

	public var request: UInt64 {
		switch self {
		case let .ask(request, _, _, _), let .focused(request, _), let .picked(request, _): request
		}
	}

	/// Nil for anything malformed.
	internal static func decode(_ data: Data, request: UInt64) -> Self? {
		struct Body: Decodable {
			var type: String
			var site: String?
			var field: Field?
			var typed: String?
			var row: UInt32?
		}

		guard request > 0, let body = try? JSONDecoder().decode(Body.self, from: data) else { return nil }

		switch body.type {
		case "ask":
			guard let site = body.site, !site.isEmpty, let field = body.field else { return nil }
			return .ask(request: request, site: site, field: field, typed: field == .password ? nil : body.typed ?? "")

		case "focused":
			guard let site = body.site, !site.isEmpty else { return nil }
			return .focused(request: request, site: site)

		case "picked":
			guard let row = body.row else { return nil }
			return .picked(request: request, row: row)

		default:
			return nil
		}
	}
}

/// One row the provider answers with: an account by name, or one to pair. Rows with `first`, at
/// the start of an answer, go at the very top of the list, above the passkeys.
public struct ChromiumSignInRow: Encodable, Equatable, Sendable {
	public var id: UInt32
	public var title: String
	public var subtitle: String?
	public var first: Bool

	public init(
		id: UInt32,
		title: String,
		subtitle: String? = nil,
		first: Bool = false
	) {
		self.id = id
		self.title = title
		self.subtitle = subtitle
		self.first = first
	}

	private enum CodingKeys: String, CodingKey {
		case id, title, subtitle, first
	}

	/// `first` only when set, as the engine reads a missing one as false.
	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(id, forKey: .id)
		try container.encode(title, forKey: .title)
		try container.encodeIfPresent(subtitle, forKey: .subtitle)
		if first { try container.encode(true, forKey: .first) }
	}
}

@MainActor
private var signInProviders: [ObjectIdentifier: (ChromiumPage, ChromiumSignInEvent) -> Void] = [:]

extension ChromiumRuntime {
	/// Whether this engine asks the app for sign-in rows (DEV-1487).
	public var supportsSignInProvider: Bool {
		optionalExports.signInProvider != nil
	}

	/// Hears the engine's asks and picks for ordinary pages. Nil stops.
	public func provideSignIn(_ handler: ((ChromiumPage, ChromiumSignInEvent) -> Void)?) {
		guard let functions = optionalExports.signInProvider else { return }

		signInProviders[ObjectIdentifier(self)] = handler
		guard handler != nil else {
			functions.setProvider(nil, nil)
			return
		}

		functions.setProvider(
			{ context, page, request, json, count in
				MainActor.assumeIsolated { ChromiumRuntime.signInAsked(context, page, request, json, count) }
			},
			Unmanaged.passUnretained(self).toOpaque()
		)
	}

	/// The rows for a request: they join Chromium's suggestions for the field, or show alone. Again
	/// for the same request replaces them; none takes them away. False when the request isn't
	/// current.
	@discardableResult
	public func answerSignIn(
		_ page: ChromiumPage,
		request: UInt64,
		rows: [ChromiumSignInRow]
	) -> Bool {
		guard
			let functions = optionalExports.signInProvider,
			state == .running, pages[page.id] === page, !page.isClosed,
			let json = try? JSONEncoder().encode(rows)
		else { return false }

		return json.withUnsafeBytes { bytes in
			functions.answer(page.id, request, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
		}
	}

	/// Fills an account into the request's form, its username and password fields by their ids,
	/// through Chromium's password manager; an empty one is left as it is. The password's bytes here
	/// are cleared once the engine has its copy, which it clears after the fill.
	public func fillSignIn(
		_ page: ChromiumPage,
		request: UInt64,
		username: String,
		password: String
	) -> Bool {
		guard
			let functions = optionalExports.signInProvider,
			state == .running, pages[page.id] === page, !page.isClosed
		else { return false }

		let account: [UInt8] = Array(username.utf8)
		var secret: [UInt8] = Array(password.utf8)
		defer {
			secret.withUnsafeMutableBytes { bytes in
				if let base = bytes.baseAddress { memset_s(base, bytes.count, 0, bytes.count) }
			}
		}
		return account.withUnsafeBufferPointer { account in
			secret.withUnsafeBufferPointer { secret in
				functions.fill(page.id, request, account.baseAddress, account.count, secret.baseAddress, secret.count)
			}
		}
	}

	/// Asks bigger than this are malformed.
	private static let maximumSignInAskBytes: Int = 4096

	private static func signInAsked(
		_ context: UnsafeMutableRawPointer?,
		_ page: UInt64,
		_ request: UInt64,
		_ json: UnsafePointer<UInt8>?,
		_ count: Int
	) {
		guard let context, let json, (1...maximumSignInAskBytes).contains(count) else { return }

		let runtime = Unmanaged<ChromiumRuntime>.fromOpaque(context).takeUnretainedValue()
		guard
			let owner = runtime.pages[page],
			let handler = signInProviders[ObjectIdentifier(runtime)],
			let event = ChromiumSignInEvent.decode(Data(bytes: json, count: count), request: request)
		else { return }

		handler(owner, event)
	}
}
