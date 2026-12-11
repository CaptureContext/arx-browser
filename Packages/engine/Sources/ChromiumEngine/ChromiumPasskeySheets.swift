import Foundation

// DEV-1442 passkey sheets and DEV-1488's passkey source, exported outside the ABI table
// (`passkey_sheet_bridge.h`).

internal typealias ChromiumPasskeySheetHandler = @convention(c) (UnsafeMutableRawPointer?, UInt64, UInt64, Bool) -> Void
internal typealias ChromiumSetPasskeySheetHandlerFunction = @convention(c) (
	ChromiumPasskeySheetHandler?,
	UnsafeMutableRawPointer?
) -> Void
internal typealias ChromiumCopyPasskeySheetFunction = @convention(c) (UInt64, UnsafeMutablePointer<CChar>?, Int) -> Int
internal typealias ChromiumActOnPasskeySheetFunction = @convention(c) (
	UInt64,
	UInt64,
	UInt64,
	Int32,
	UInt32,
	UnsafePointer<CChar>?,
	UnsafePointer<CChar>?
) -> Bool
internal typealias ChromiumSetPasskeySourceFunction = @convention(c) (Int32) -> Void

/// The passkey sheets' exports, all present or none.
internal struct ChromiumPasskeySheetFunctions {
	internal var setHandler: ChromiumSetPasskeySheetHandlerFunction
	internal var copy: ChromiumCopyPasskeySheetFunction
	internal var act: ChromiumActOnPasskeySheetFunction
	internal var setSource: ChromiumSetPasskeySourceFunction

	internal init(
		setHandler: ChromiumSetPasskeySheetHandlerFunction,
		copy: ChromiumCopyPasskeySheetFunction,
		act: ChromiumActOnPasskeySheetFunction,
		setSource: ChromiumSetPasskeySourceFunction
	) {
		self.setHandler = setHandler
		self.copy = copy
		self.act = act
		self.setSource = setSource
	}

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let setHandler = dlsym(handle, "ArxEngineSetPasskeySheetHandler"),
			let copy = dlsym(handle, "ArxEngineCopyPasskeySheet"),
			let act = dlsym(handle, "ArxEnginePasskeySheetAct"),
			let setSource = dlsym(handle, "ArxEngineSetPasskeySource")
		else { return nil }

		return .init(
			setHandler: unsafeBitCast(setHandler, to: ChromiumSetPasskeySheetHandlerFunction.self),
			copy: unsafeBitCast(copy, to: ChromiumCopyPasskeySheetFunction.self),
			act: unsafeBitCast(act, to: ChromiumActOnPasskeySheetFunction.self),
			setSource: unsafeBitCast(setSource, to: ChromiumSetPasskeySourceFunction.self)
		)
	}
}

/// A page's passkey request at the step a person sees, as the engine lists it.
public struct ChromiumPasskeySheet: Decodable, Equatable, Sendable {
	public struct Mechanism: Decodable, Equatable, Sendable {
		public var name: String
		public var detail: String

		/// `applePasswords`, `phone`, `securityKey`, `thisDevice`, `password` or `other`.
		public var kind: String

		public init(
			name: String,
			detail: String = "",
			kind: String = "other"
		) {
			self.name = name
			self.detail = detail
			self.kind = kind
		}
	}

	public struct Account: Decodable, Equatable, Sendable {
		public var name: String
		public var displayName: String

		public init(
			name: String,
			displayName: String = ""
		) {
			self.name = name
			self.displayName = displayName
		}
	}

	public struct Pin: Decodable, Equatable, Sendable {
		/// `entry`, `setup` or `change`.
		public var mode: String
		public var minimumLength: Int

		/// -1 when unknown.
		public var attempts: Int

		public init(
			mode: String,
			minimumLength: Int = 4,
			attempts: Int = -1
		) {
			self.mode = mode
			self.minimumLength = minimumLength
			self.attempts = attempts
		}
	}

	public var token: UInt64

	/// Changes with each step and each change to it; an answer names the one the person saw.
	public var revision: UInt64

	/// `mechanisms`, `priority`, `accounts`, `phone`, `pin` or `message`.
	public var step: String

	/// Chrome's own name for the step.
	public var stage: String
	public var site: String
	public var create: Bool
	public var title: String
	public var description: String
	public var details: [String]
	public var error: String
	public var hint: String
	public var busy: Bool

	/// Button labels; empty when the step has no such button.
	public var accept: String
	public var acceptEnabled: Bool
	public var cancel: String
	public var back: String
	public var mechanisms: [Mechanism]

	/// An index into `mechanisms`, or -1.
	public var priority: Int
	public var accounts: [Account]
	public var qr: String

	/// A security key works too while the QR code is up (DEV-1504).
	public var securityKey: Bool
	public var pin: Pin?

	public init(
		token: UInt64,
		revision: UInt64 = 1,
		step: String,
		stage: String = "",
		site: String = "",
		create: Bool = false,
		title: String = "",
		description: String = "",
		details: [String] = [],
		error: String = "",
		hint: String = "",
		busy: Bool = false,
		accept: String = "",
		acceptEnabled: Bool = false,
		cancel: String = "",
		back: String = "",
		mechanisms: [Mechanism] = [],
		priority: Int = -1,
		accounts: [Account] = [],
		qr: String = "",
		securityKey: Bool = false,
		pin: Pin? = nil
	) {
		self.token = token
		self.revision = revision
		self.step = step
		self.stage = stage
		self.site = site
		self.create = create
		self.title = title
		self.description = description
		self.details = details
		self.error = error
		self.hint = hint
		self.busy = busy
		self.accept = accept
		self.acceptEnabled = acceptEnabled
		self.cancel = cancel
		self.back = back
		self.mechanisms = mechanisms
		self.priority = priority
		self.accounts = accounts
		self.qr = qr
		self.securityKey = securityKey
		self.pin = pin
	}

	private enum CodingKeys: String, CodingKey {
		case token, revision, step, stage, site, create, title, description, details, error, hint, busy
		case accept, acceptEnabled, cancel, back, mechanisms, priority, accounts, qr, securityKey, pin
	}

	public init(from decoder: any Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		guard
			let token = UInt64(try values.decode(String.self, forKey: .token)),
			let revision = UInt64(try values.decode(String.self, forKey: .revision))
		else { throw DecodingError.dataCorruptedError(forKey: .token, in: values, debugDescription: "token") }

		self.token = token
		self.revision = revision
		self.step = try values.decode(String.self, forKey: .step)
		self.stage = try values.decodeIfPresent(String.self, forKey: .stage) ?? ""
		self.site = try values.decodeIfPresent(String.self, forKey: .site) ?? ""
		self.create = try values.decodeIfPresent(Bool.self, forKey: .create) ?? false
		self.title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
		self.description = try values.decodeIfPresent(String.self, forKey: .description) ?? ""
		self.details = try values.decodeIfPresent([String].self, forKey: .details) ?? []
		self.error = try values.decodeIfPresent(String.self, forKey: .error) ?? ""
		self.hint = try values.decodeIfPresent(String.self, forKey: .hint) ?? ""
		self.busy = try values.decodeIfPresent(Bool.self, forKey: .busy) ?? false
		self.accept = try values.decodeIfPresent(String.self, forKey: .accept) ?? ""
		self.acceptEnabled = try values.decodeIfPresent(Bool.self, forKey: .acceptEnabled) ?? false
		self.cancel = try values.decodeIfPresent(String.self, forKey: .cancel) ?? ""
		self.back = try values.decodeIfPresent(String.self, forKey: .back) ?? ""
		self.mechanisms = try values.decodeIfPresent([Mechanism].self, forKey: .mechanisms) ?? []
		self.priority = try values.decodeIfPresent(Int.self, forKey: .priority) ?? -1
		self.accounts = try values.decodeIfPresent([Account].self, forKey: .accounts) ?? []
		self.qr = try values.decodeIfPresent(String.self, forKey: .qr) ?? ""
		// An engine built before DEV-1504 doesn't say.
		self.securityKey = try values.decodeIfPresent(Bool.self, forKey: .securityKey) ?? false
		self.pin = try values.decodeIfPresent(Pin.self, forKey: .pin)
	}
}

/// What a person did on a passkey sheet (`ArxPasskeySheetAction`).
public enum ChromiumPasskeySheetAction: Equatable, Sendable {
	case cancel
	case accept
	case back
	case chooseMechanism(Int)
	case chooseAccount(Int)
	case enterPin(String, confirmation: String?)
}

/// Where passkey requests go (the Passkeys setting), as the engine numbers it.
public enum ChromiumPasskeySource: Int32, Sendable {
	case alwaysAsk = 0
	case applePasswords = 1
	case chromium = 2
}

@MainActor
private var passkeySheetHandlers: [ObjectIdentifier: (ChromiumPage, UInt64, Bool) -> Void] = [:]

extension ChromiumRuntime {
	public var supportsPasskeySheets: Bool { optionalExports.passkeySheets != nil }

	/// Hears each page's passkey sheet open, change and close (`false`). Nil stops: the engine
	/// cancels open requests and later ones get Chrome's own dialog.
	public func observePasskeySheets(_ handler: ((ChromiumPage, UInt64, Bool) -> Void)?) {
		guard let functions = optionalExports.passkeySheets else { return }
		let key = ObjectIdentifier(self)
		passkeySheetHandlers[key] = handler
		guard handler != nil else {
			functions.setHandler(nil, nil)
			return
		}

		functions.setHandler(
			{ context, page, token, isOpen in
				MainActor.assumeIsolated {
					guard let context else { return }
					let runtime = Unmanaged<ChromiumRuntime>.fromOpaque(context).takeUnretainedValue()
					guard
						let owner = runtime.pages[page],
						let handler = passkeySheetHandlers[ObjectIdentifier(runtime)]
					else { return }

					handler(owner, token, isOpen)
				}
			},
			Unmanaged.passUnretained(self).toOpaque()
		)
	}

	/// The page's open passkey sheet, or nil.
	public func passkeySheet(on page: ChromiumPage) -> ChromiumPasskeySheet? {
		guard
			state == .running,
			pages[page.identifier] === page,
			let functions = optionalExports.passkeySheets,
			let json = Self.copyPasskeySheetJSON({ functions.copy(page.identifier, $0, $1) })
		else { return nil }

		return ChromiumReply.decode(ChromiumPasskeySheet.self, from: json)
	}

	/// Acts on the sheet at `revision` (any revision for Cancel). False for a sheet that's gone,
	/// a step that changed since, or an action the step doesn't offer.
	@discardableResult
	public func actOnPasskeySheet(
		on page: ChromiumPage,
		token: UInt64,
		revision: UInt64,
		action: ChromiumPasskeySheetAction
	) -> Bool {
		guard
			state == .running,
			pages[page.identifier] === page,
			let functions = optionalExports.passkeySheets
		else { return false }

		let (code, index, pin, confirmation): (Int32, Int, String?, String?) = switch action {
		case .cancel: (0, 0, nil, nil)
		case .accept: (1, 0, nil, nil)
		case .back: (2, 0, nil, nil)
		case let .chooseMechanism(index): (3, index, nil, nil)
		case let .chooseAccount(index): (4, index, nil, nil)
		case let .enterPin(pin, confirmation): (5, 0, pin, confirmation)
		}
		guard index >= 0, index <= Int(UInt32.max) else { return false }

		return withOptionalCString(pin) { pin in
			withOptionalCString(confirmation) { confirmation in
				functions.act(page.identifier, token, revision, code, UInt32(index), pin, confirmation)
			}
		}
	}

	/// Where later passkey requests go for profiles without a route of their own. It only sets a value, so
	/// it may come before the engine runs.
	public func setPasskeySource(_ source: ChromiumPasskeySource) {
		guard let functions = optionalExports.passkeySheets
		else { return }

		functions.setSource(source.rawValue)
	}

	/// Reads a buffer-copying export: asks for the length, then copies. Nil for none.
	private static func copyPasskeySheetJSON(_ copy: (UnsafeMutablePointer<CChar>?, Int) -> Int) -> Data? {
		let length = copy(nil, 0)
		guard length > 0, length < 16 << 20 else { return nil }
		var buffer = [CChar](repeating: 0, count: length + 1)
		let copied = buffer.withUnsafeMutableBufferPointer { copy($0.baseAddress, $0.count) }
		guard copied == length else { return nil }
		return Data(buffer.prefix(length).map { UInt8(bitPattern: $0) })
	}
}

private func withOptionalCString<Result>(
	_ value: String?,
	_ body: (UnsafePointer<CChar>?) -> Result
) -> Result {
	guard let value else { return body(nil) }
	return value.withCString { body($0) }
}
