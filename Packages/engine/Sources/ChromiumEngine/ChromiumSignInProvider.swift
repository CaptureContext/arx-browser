import Foundation
import os

/// The sign-in calls' own reasons, beside the app's Apple Passwords log (DEV-1487). Reason names
/// only: never a page, a site or a field's value.
private let signInLog: Logger = .init(subsystem: "dev.capturecontext.arx", category: "ApplePasswords")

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

/// `bool ArxEngineOpenSignInList(page, request)`: Arx's key for the request's field was clicked
/// (DEV-1487). Optional on its own: an engine without it shows no key.
internal typealias ChromiumOpenSignInListFunction = @convention(c) (UInt64, UInt64) -> Bool

internal let ChromiumSetSignInProviderSymbol: String = "ArxEngineSetSignInProvider"
internal let ChromiumOpenSignInListSymbol: String = "ArxEngineOpenSignInList"

/// `bool ArxEngineRefreshSignIn(page, request)`: Chromium asks again for the request's field, so
/// the list comes back whole after pairing (DEV-1487). Optional on its own.
internal let ChromiumRefreshSignInSymbol: String = "ArxEngineRefreshSignIn"
internal let ChromiumAnswerSignInSymbol: String = "ArxEngineAnswerSignIn"

/// `void ArxEngineSetSignInProviderKinds(kinds)` (DEV-1496, DEV-1494): the field kinds beyond a
/// sign-in's the provider asks about, as bits. Optional on its own: an engine without it asks about
/// sign-in fields only.
internal typealias ChromiumSetSignInProviderKindsFunction = @convention(c) (UInt32) -> Void
internal let ChromiumSetSignInProviderKindsSymbol: String = "ArxEngineSetSignInProviderKinds"
internal let ChromiumFillSignInSymbol: String = "ArxEngineFillSignIn"

/// The three exports, all or none.
internal struct ChromiumSignInProviderFunctions {
	internal var setProvider: ChromiumSetSignInProviderFunction
	internal var answer: ChromiumAnswerSignInFunction
	internal var fill: ChromiumFillSignInFunction

	/// Opens Arx's list from its key; nil on engines before it.
	internal var openList: ChromiumOpenSignInListFunction?

	/// Asks Chromium again for a request's field; nil on engines before it.
	internal var refresh: ChromiumOpenSignInListFunction?

	/// Asks about new-password and one-time-code fields too; nil on engines before it.
	internal var setKinds: ChromiumSetSignInProviderKindsFunction? = nil

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let setProvider = dlsym(handle, ChromiumSetSignInProviderSymbol),
			let answer = dlsym(handle, ChromiumAnswerSignInSymbol),
			let fill = dlsym(handle, ChromiumFillSignInSymbol)
		else { return nil }

		return .init(
			setProvider: unsafeBitCast(setProvider, to: ChromiumSetSignInProviderFunction.self),
			answer: unsafeBitCast(answer, to: ChromiumAnswerSignInFunction.self),
			fill: unsafeBitCast(fill, to: ChromiumFillSignInFunction.self),
			openList: dlsym(handle, ChromiumOpenSignInListSymbol).map { unsafeBitCast($0, to: ChromiumOpenSignInListFunction.self) },
			refresh: dlsym(handle, ChromiumRefreshSignInSymbol).map { unsafeBitCast($0, to: ChromiumOpenSignInListFunction.self) },
			setKinds: dlsym(handle, ChromiumSetSignInProviderKindsSymbol).map { unsafeBitCast($0, to: ChromiumSetSignInProviderKindsFunction.self) }
		)
	}
}

/// What the engine asks the app's sign-in provider. Never a password or a field's value, except
/// what the person typed into an account field.
public enum ChromiumSignInEvent: Equatable, Sendable {
	public enum Field: Equatable, Sendable {
		case username, password

		/// A new password of a sign-up or change-password form, and the field's `maxlength` when the
		/// page set one (DEV-1496). Asked about only once the provider set its kinds.
		case newPassword(maxLength: Int?)

		/// A field marked `autocomplete="one-time-code"` (DEV-1494). Likewise.
		case oneTimeCode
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

	/// Where an extension owns the request's sign-in field (DEV-1487): Arx's key shows at the field,
	/// in the page view's points from its top left, or goes with nil, the field having moved, lost
	/// focus or gone.
	/// `reason` names why it went: one of the engine's own names, such as `focusChanged`.
	case key(request: UInt64, field: CGRect?, isRightToLeft: Bool, reason: String? = nil)

	/// A click on the key found the engine's state off (`notCurrent`, `noDocument`, `focusMoved`,
	/// …): the engine's own names, for the log; `focusMoved` still opens the list.
	case keyClicked(request: UInt64, reason: String)

	/// How asking Chromium again for the request's field went (`asked`, `waitsForFocus`,
	/// `notCurrent`, …): the engine's own names, for the log.
	case refreshed(request: UInt64, reason: String)

	public var request: UInt64 {
		switch self {
		case let .ask(request, _, _, _), let .focused(request, _), let .picked(request, _), let .key(request, _, _, _), let .keyClicked(request, _),
			let .refreshed(request, _): request
		}
	}

	/// Only a short name of letters, as the engine sends: never anything else in the log.
	internal static func reasonName(_ reason: String?) -> String? {
		guard let reason, (1...32).contains(reason.count), reason.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
		return reason
	}

	/// Nil for anything malformed.
	internal static func decode(_ data: Data, request: UInt64) -> Self? {
		struct Body: Decodable {
			var type: String
			var site: String?
			var field: String?
			var maxLength: Int?
			var typed: String?
			var row: UInt32?
			var state: String?
			var x: Double?
			var y: Double?
			var width: Double?
			var height: Double?
			var rtl: Bool?
			var reason: String?
		}

		guard request > 0, let body = try? JSONDecoder().decode(Body.self, from: data) else { return nil }

		switch body.type {
		case "ask":
			guard let site = body.site, !site.isEmpty else { return nil }
			let field: Field
			switch body.field {
			case "username": field = .username
			case "password": field = .password
			case "newPassword": field = .newPassword(maxLength: body.maxLength.flatMap { $0 > 0 ? $0 : nil })
			case "oneTimeCode": field = .oneTimeCode
			default: return nil
			}
			// What an account field holds; never anything else's.
			return .ask(request: request, site: site, field: field, typed: field == .username ? body.typed ?? "" : nil)

		case "focused":
			guard let site = body.site, !site.isEmpty else { return nil }
			return .focused(request: request, site: site)

		case "picked":
			guard let row = body.row else { return nil }
			return .picked(request: request, row: row)
		case "key":
			switch body.state {
			case "hidden":
				return .key(request: request, field: nil, isRightToLeft: false, reason: reasonName(body.reason))
			case "click":
				guard let reason = reasonName(body.reason) else { return nil }
				return .keyClicked(request: request, reason: reason)
			case "shown":
				guard
					let x = body.x, let y = body.y, let width = body.width, let height = body.height,
					[x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0
				else { return nil }

				return .key(request: request, field: CGRect(x: x, y: y, width: width, height: height), isRightToLeft: body.rtl ?? false)
			default:
				return nil
			}

		case "refresh":
			guard let reason = reasonName(body.reason) else { return nil }
			return .refreshed(request: request, reason: reason)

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

	/// Has the engine ask about new-password fields and one-time-code fields too (DEV-1496,
	/// DEV-1494), or stop. False on an engine that predates it, which asks about sign-in fields only.
	@discardableResult
	public func setSignInFieldKinds(
		newPassword: Bool,
		oneTimeCode: Bool
	) -> Bool {
		guard let setKinds = optionalExports.signInProvider?.setKinds else { return false }
		setKinds((newPassword ? 1 : 0) | (oneTimeCode ? 2 : 0))
		return true
	}

	/// Whether this engine shows Arx's key where an extension owns a sign-in field (DEV-1487).
	public var supportsSignInKey: Bool {
		optionalExports.signInProvider?.openList != nil
	}

	/// Opens Arx's list from its key for the request's field: below the field, over the extension's.
	/// False when the request isn't current or the field lost focus.
	@discardableResult
	public func openSignInList(
		_ page: ChromiumPage,
		request: UInt64
	) -> Bool {
		guard let open = optionalExports.signInProvider?.openList else {
			signInLog.notice("open: skipped (engine doesn't export it), request \(request, privacy: .public)")
			return false
		}
		guard state == .running, pages[page.id] === page, !page.isClosed else {
			let reason: String = state == .running ? "pageGone" : "notRunning"
			signInLog.notice("open: skipped (\(reason, privacy: .public)), request \(request, privacy: .public)")
			return false
		}

		return open(page.id, request)
	}

	/// Has Chromium ask again for the request's field, as a click does, so its list comes back
	/// whole once the provider has more for it. False when the request isn't current or the engine
	/// predates it.
	@discardableResult
	public func refreshSignIn(
		_ page: ChromiumPage,
		request: UInt64
	) -> Bool {
		guard let refresh = optionalExports.signInProvider?.refresh else {
			signInLog.notice("refresh: skipped (engine doesn't export it), request \(request, privacy: .public)")
			return false
		}
		guard state == .running, pages[page.id] === page, !page.isClosed else {
			let reason: String = state == .running ? "pageGone" : "notRunning"
			signInLog.notice("refresh: skipped (\(reason, privacy: .public)), request \(request, privacy: .public)")
			return false
		}

		return refresh(page.id, request)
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
