import BrowserCore
import Foundation
import _Dependencies

/// A website's passkey request at a step that needs the person (DEV-1442): choosing how to sign
/// in, confirming a passkey, picking an account, scanning a code with a phone, a security key's
/// PIN, or a message with buttons. The engine keeps the request; the app draws each step and
/// answers it.
public struct BrowserPasskeySheet: Equatable, Sendable {
	/// What the step asks for, and so how the sheet lays it out.
	public enum Step: String, Equatable, Sendable {
		case mechanisms
		case priority
		case accounts
		case phone
		case pin
		case message
	}

	/// A way to sign in or save the passkey.
	public struct Mechanism: Equatable, Sendable {
		public enum Kind: String, Equatable, Sendable {
			case applePasswords
			case phone
			case securityKey
			case thisDevice
			case password
			case other
		}

		public var name: String
		public var detail: String
		public var kind: Kind

		public init(
			name: String,
			detail: String = "",
			kind: Kind = .other
		) {
			self.name = name
			self.detail = detail
			self.kind = kind
		}
	}

	public struct Account: Equatable, Sendable {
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

	public struct Pin: Equatable, Sendable {
		public enum Mode: String, Equatable, Sendable {
			case entry
			case setup
			case change
		}

		public var mode: Mode
		public var minimumLength: Int

		/// Attempts left before the key locks; nil when unknown.
		public var attemptsLeft: Int?

		public init(
			mode: Mode,
			minimumLength: Int = 4,
			attemptsLeft: Int? = nil
		) {
			self.mode = mode
			self.minimumLength = minimumLength
			self.attemptsLeft = attemptsLeft
		}
	}

	/// Names this request; a later one for the same tab has another.
	public var token: UInt64

	/// The step and its state the person sees; an answer names it.
	public var revision: UInt64
	public var step: Step

	/// The engine's name for the step, for diagnostics.
	public var stage: String

	/// The website's relying party ID, such as `example.com`.
	public var site: String

	/// Saving a new passkey, not signing in.
	public var isCreating: Bool
	public var title: String
	public var message: String
	public var details: [String]
	public var error: String
	public var hint: String
	public var isBusy: Bool

	/// The main button's label; nil when the step has none.
	public var acceptTitle: String?
	public var acceptIsEnabled: Bool
	public var cancelTitle: String?

	/// "Use a different passkey" and the like: back to the ways to sign in.
	public var backTitle: String?
	public var mechanisms: [Mechanism]
	public var priority: Int?
	public var accounts: [Account]

	/// What a phone scans to sign in, at the `phone` step.
	public var phoneCode: String?

	/// A security key works too while the phone's code is up: Chromium offers the two as one way,
	/// "Use a phone, tablet, or security key" (DEV-1504).
	public var acceptsSecurityKey: Bool
	public var pin: Pin?

	public init(
		token: UInt64,
		revision: UInt64 = 1,
		step: Step,
		stage: String = "",
		site: String = "",
		isCreating: Bool = false,
		title: String = "",
		message: String = "",
		details: [String] = [],
		error: String = "",
		hint: String = "",
		isBusy: Bool = false,
		acceptTitle: String? = nil,
		acceptIsEnabled: Bool = false,
		cancelTitle: String? = nil,
		backTitle: String? = nil,
		mechanisms: [Mechanism] = [],
		priority: Int? = nil,
		accounts: [Account] = [],
		phoneCode: String? = nil,
		acceptsSecurityKey: Bool = false,
		pin: Pin? = nil
	) {
		self.token = token
		self.revision = revision
		self.step = step
		self.stage = stage
		self.site = site
		self.isCreating = isCreating
		self.title = title
		self.message = message
		self.details = details
		self.error = error
		self.hint = hint
		self.isBusy = isBusy
		self.acceptTitle = acceptTitle
		self.acceptIsEnabled = acceptIsEnabled
		self.cancelTitle = cancelTitle
		self.backTitle = backTitle
		self.mechanisms = mechanisms
		self.priority = priority
		self.accounts = accounts
		self.phoneCode = phoneCode
		self.acceptsSecurityKey = acceptsSecurityKey
		self.pin = pin
	}
}

/// What the person did on a passkey sheet.
public enum BrowserPasskeySheetAction: Equatable, Sendable {
	case cancel
	case accept
	case back
	case chooseMechanism(Int)
	case chooseAccount(Int)
	case enterPin(String, confirmation: String?)
}

/// A tab's passkey sheet opened or changed, or closed (`sheet` nil).
public struct BrowserPasskeySheetEvent: Equatable, Sendable {
	public var tabID: Tab.ID
	public var sheet: BrowserPasskeySheet?

	public init(
		tabID: Tab.ID,
		sheet: BrowserPasskeySheet?
	) {
		self.tabID = tabID
		self.sheet = sheet
	}
}

/// Where a website's passkey requests go (DEV-1488): Settings › General › Autofill › Passkeys,
/// and each profile's own choice (DEV-1492, ``SignInSettings``). Apple Passwords is one store for
/// the Mac account whichever profile asks, and a passkey kept on a phone or security key belongs
/// to no profile.
public enum PasskeySource: String, CaseIterable, Codable, Equatable, Sendable {
	/// Arx's sheet lists every way, Apple Passwords included.
	case alwaysAsk

	/// Straight to the macOS passkey prompt; no Arx sheet unless Apple Passwords can't take the
	/// request.
	case applePasswords

	/// Arx's sheet without Apple Passwords: a phone, a tablet or a security key.
	case chromium

	public static let `default`: Self = .alwaysAsk
}

/// Passkey sheets (DEV-1442) and the app-wide passkey source (DEV-1488) for an engine without
/// sign-in routes (``BrowserSignInRoutesClient``). Unavailable by default:
/// with nobody listening, the engine shows Chrome's own dialog.
public struct BrowserPasskeySheetClient: Sendable {
	public var events: @MainActor @Sendable () -> AsyncStream<BrowserPasskeySheetEvent>

	/// Acts on the step at a revision (any for Cancel). False when the request is gone, its step
	/// changed since, or the step doesn't offer the action.
	public var act: @MainActor @Sendable (Tab.ID, _ token: UInt64, _ revision: UInt64, BrowserPasskeySheetAction) -> Bool
	public var setSource: @MainActor @Sendable (PasskeySource) -> Void

	public init(
		events: @escaping @MainActor @Sendable () -> AsyncStream<BrowserPasskeySheetEvent> = { .finished },
		act: @escaping @MainActor @Sendable (Tab.ID, UInt64, UInt64, BrowserPasskeySheetAction) -> Bool = { _, _, _, _ in false },
		setSource: @escaping @MainActor @Sendable (PasskeySource) -> Void = { _ in }
	) {
		self.events = events
		self.act = act
		self.setSource = setSource
	}
}

extension BrowserPasskeySheetClient: DependencyKey {
	public static var liveValue: Self { .init() }
	public static var testValue: Self { .init() }
}

extension DependencyValues {
	public var passkeySheets: BrowserPasskeySheetClient {
		get { self[BrowserPasskeySheetClient.self] }
		set { self[BrowserPasskeySheetClient.self] = newValue }
	}
}
