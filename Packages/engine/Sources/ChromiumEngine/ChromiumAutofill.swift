import ChromiumBridge
import CoreGraphics
import Foundation

/// ABI52 (DEV-875, DEV-893). One suggestion for a page's focused field. It names an
/// account, an address or a masked card; never a password, card number or code.
public struct ChromiumAutofillItem: Decodable, Equatable, Sendable {
	public enum Kind: String, Decodable, Equatable, Sendable {
		case password

		/// A passkey for the page's conditional request (DEV-558); macOS asks to verify it.
		case passkey
		case address
		case card

		/// Something typed into this field before.
		case text

		/// An entry of the page's own list for the field (`<datalist>`).
		case listed

		/// Undoes the last fill.
		case undo
		case managePasswords
		case manageAddresses
		case manageCards

		/// DEV-1487 (the Apple Passwords experiment): a row the app's sign-in provider offered.
		case applePassword

		/// DEV-1487, a list grouped by source: Chromium's row that opens the passkey sheet's step for
		/// a phone, tablet or security key.
		case passkeyFromAnotherDevice

		/// DEV-1487, a list grouped by source: the engine's row that opens the Passwords app, last in
		/// the list. Accepting it hides the list with `open` set to `passwordsApp`.
		case openPasswords

		/// DEV-1487, a list grouped by source: a source, which shows its rows when accepted.
		case source

		/// DEV-1487, a list grouped by source: back from a source's rows to the sources.
		case back
	}

	/// Where a sign-in row comes from, in a list grouped by source (DEV-1487).
	public enum Source: String, Decodable, Equatable, Sendable {
		case applePasswords
		case passkeys
		case saved
		case typed
		case listed
	}

	/// The suggestion's index in native's list; accept it with this.
	public var index: UInt32
	public var kind: Kind
	public var title: String
	public var subtitle: String?

	/// For a source or back row: which source, and how many rows it has.
	public var source: Source?
	public var count: Int?

	/// For a passkey (DEV-1487): where it's kept, as Chromium recorded the credential:
	/// `applePasswords` (iCloud Keychain), `profile` (the profile's own authenticator) or `other`.
	/// A name this build doesn't know reads as nil.
	public var store: String?

	public init(
		index: UInt32,
		kind: Kind,
		title: String,
		subtitle: String? = nil,
		source: Source? = nil,
		count: Int? = nil,
		store: String? = nil
	) {
		self.index = index
		self.kind = kind
		self.title = title
		self.subtitle = subtitle
		self.source = source
		self.count = count
		self.store = store
	}
}

/// The suggestions shown for a page's focused field.
public struct ChromiumAutofillSuggestions: Equatable, Sendable {
	public enum Product: String, Decodable, Equatable, Sendable {
		case password, address, card, other
	}

	public var page: UInt64
	public var session: UInt64
	public var product: Product

	/// The field, in the page view's points from its top left.
	public var field: CGRect
	public var isRightToLeft: Bool

	/// The item index the arrow keys chose, if any.
	public var selected: UInt32?
	public var items: [ChromiumAutofillItem]

	/// A list Arx's key opened (DEV-1487): below the field, over an extension's list, even where
	/// there's no room below.
	public var staysBelow: Bool

	/// A sign-in list grouped by source (DEV-1487), as the engine built it. Its Open Passwords row
	/// can be turned off, so the rows alone don't say.
	public var isGrouped: Bool

	/// The page asked for a passkey but Chromium had no security key or phone flow for it, so the
	/// list has no passkey from another device (DEV-1487).
	public var anotherDeviceWithheld: Bool

	public init(
		page: UInt64,
		session: UInt64,
		product: Product,
		field: CGRect,
		isRightToLeft: Bool,
		selected: UInt32?,
		items: [ChromiumAutofillItem],
		staysBelow: Bool = false,
		isGrouped: Bool = false,
		anotherDeviceWithheld: Bool = false
	) {
		self.page = page
		self.session = session
		self.product = product
		self.field = field
		self.isRightToLeft = isRightToLeft
		self.selected = selected
		self.items = items
		self.staysBelow = staysBelow
		self.isGrouped = isGrouped
		self.anotherDeviceWithheld = anotherDeviceWithheld
	}
}

public enum ChromiumAutofillEvent: Equatable, Sendable {
	public enum SettingsList: String, Decodable, Equatable, Sendable {
		case passwords, addresses, cards

		/// Not a Settings list: the Passwords app (DEV-1487, the row that opens it).
		case passwordsApp
	}

	case shown(ChromiumAutofillSuggestions)

	/// `open` asks for that Settings list: a Manage item was chosen. `reason` names why the list
	/// went, for diagnostics only (DEV-1487): `accepted`, `dismissed`, `noSuggestions` and the like.
	case hidden(page: UInt64, session: UInt64, open: SettingsList?, reason: String? = nil)

	public var page: UInt64 {
		switch self {
		case let .shown(suggestions): suggestions.page
		case let .hidden(page, _, _, _): page
		}
	}
}

/// When a fill asks the device owner (Touch ID or the login password) first.
public enum ChromiumAutofillAuthentication: Equatable, Sendable {
	/// Passwords and cards ask.
	case askDeviceOwner

	/// Passwords fill at once; cards still ask.
	case fillPasswordsWithoutAsking

	/// Every fill that would ask is refused.
	case refuse

	internal var native: ArxAutofillAuthentication {
		switch self {
		case .askDeviceOwner: ARX_AUTOFILL_ASK_DEVICE_OWNER
		case .fillPasswordsWithoutAsking: ARX_AUTOFILL_FILL_PASSWORDS_WITHOUT_ASKING
		case .refuse: ARX_AUTOFILL_REFUSE_AUTHENTICATED_FILLS
		}
	}
}

/// Autofill observers. Native owns the suggestions and their sessions.
@MainActor
internal final class ChromiumAutofill {
	internal static let maximumSize: Int = 64 * 1_024

	private let api: ArxEngineAPI
	private var observers: [UUID: AsyncStream<ChromiumAutofillEvent>.Continuation] = [:]

	internal init(api: ArxEngineAPI) {
		self.api = api
	}

	internal var isAvailable: Bool {
		api.accept_autofill_suggestion != nil
		&& api.select_autofill_suggestion != nil
		&& api.dismiss_autofill_suggestions != nil
		&& api.set_autofill_authentication != nil
	}

	internal func events() -> AsyncStream<ChromiumAutofillEvent> {
		let token = UUID()
		let (stream, continuation) = AsyncStream<ChromiumAutofillEvent>.makeStream()
		observers[token] = continuation
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor [weak self] in self?.observers[token] = nil }
		}
		return stream
	}

	internal func changed(
		page: UInt64,
		session: UInt64,
		json: UnsafePointer<UInt8>?,
		count: Int
	) {
		guard let json, (1...Self.maximumSize).contains(count)
		else { return }

		guard let event = Self.event(page: page, session: session, body: Data(bytes: json, count: count))
		else { return }

		for continuation in observers.values { continuation.yield(event) }
	}

	internal func accept(
		page: UInt64,
		session: UInt64,
		index: UInt32
	) -> Bool {
		api.accept_autofill_suggestion?(page, session, index) ?? false
	}

	internal func select(
		page: UInt64,
		session: UInt64,
		index: UInt32?
	) {
		api.select_autofill_suggestion?(page, session, index.map { Int32(clamping: $0) } ?? -1)
	}

	internal func dismiss(
		page: UInt64,
		session: UInt64
	) {
		api.dismiss_autofill_suggestions?(page, session)
	}

	internal func configure(
		_ mode: ChromiumAutofillAuthentication,
		passwordReason: String,
		cardReason: String
	) {
		guard let set = api.set_autofill_authentication else { return }

		passwordReason.withCString { password in
			cardReason.withCString { card in set(mode.native, password, card) }
		}
	}

	internal func stop() {
		for continuation in observers.values { continuation.finish() }
		observers.removeAll()
	}

	/// A short word from native, or nil.
	private static func reason(_ text: String) -> String? {
		guard (1...32).contains(text.count), text.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }

		return text
	}

	internal static func event(
		page: UInt64,
		session: UInt64,
		body: Data
	) -> ChromiumAutofillEvent? {
		struct Native: Decodable {
			var state: String
			var open: ChromiumAutofillEvent.SettingsList?
			var reason: String?
			var product: ChromiumAutofillSuggestions.Product?
			var x: Double?
			var y: Double?
			var width: Double?
			var height: Double?
			var rtl: Bool?
			var selected: Int?
			var below: Bool?
			var grouped: Bool?
			var withheld: String?
			var items: [ChromiumAutofillItem]?
		}

		guard let native = ChromiumReply.decode(Native.self, from: body)
		else { return nil }

		switch native.state {
		case "hidden":
			return .hidden(page: page, session: session, open: native.open, reason: native.reason.flatMap(Self.reason))

		case "shown":
			guard
				let x = native.x, let y = native.y,
				let width = native.width, let height = native.height,
				[x, y, width, height].allSatisfy(\.isFinite),
				width >= 0, height >= 0,
				let items = native.items, !items.isEmpty
			else { return nil }

			let selected = native.selected.flatMap { index in
				items.contains(where: { $0.index == index }) ? UInt32(index) : nil
			}
			return .shown(.init(
				page: page,
				session: session,
				product: native.product ?? .other,
				field: CGRect(x: x, y: y, width: width, height: height),
				isRightToLeft: native.rtl ?? false,
				selected: selected,
				items: items,
				staysBelow: native.below ?? false,
				isGrouped: native.grouped ?? false,
				anotherDeviceWithheld: native.withheld == "anotherDevice"
			))

		default:
			return nil
		}
	}
}
