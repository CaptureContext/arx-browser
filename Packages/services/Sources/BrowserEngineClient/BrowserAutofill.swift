import BrowserCore
import CoreGraphics
import Foundation

/// One autofill suggestion for a tab's focused field (DEV-875, DEV-893). It names a
/// saved account, an address or a masked card; the engine keeps every value.
public struct BrowserAutofillItem: Equatable, Identifiable, Sendable {
	public enum Kind: Equatable, Sendable {
		case password

		/// A passkey the page asked for (DEV-558). Choosing it signs in; macOS asks to verify it.
		case passkey

		/// An account from Apple Passwords, or the row to pair with it (DEV-1487, the Apple Passwords
		/// experiment). Arx's sign-in provider answered the engine with these rows; Chromium never sees
		/// them.
		case applePassword
		case address
		case card

		/// Something typed into this field before.
		case text

		/// An entry of the page's own list for the field.
		case listed
		case undo
		case manage(BrowserAutofillList)

		/// In a list grouped by source (DEV-1487): signing in with a passkey from a phone, tablet or
		/// security key, which opens the passkey sheet's step for it.
		case passkeyFromAnotherDevice

		/// In a list grouped by source (DEV-1487): opens the Passwords app. Always the list's last row.
		case openPasswords

		/// In a list grouped by source (DEV-1487): a source and how many rows it has. Choosing it
		/// shows them.
		case source(BrowserAutofillSource, count: Int)

		/// In a list grouped by source: back from a source's rows to all the sources.
		case back(BrowserAutofillSource)
	}

	/// The engine's index for this suggestion.
	public var id: UInt32
	public var kind: Kind
	public var title: String
	public var subtitle: String?

	/// Where a passkey is kept (DEV-1487); nil for other rows, and where the engine didn't say.
	public var store: PasskeyStore?

	public init(
		id: UInt32,
		kind: Kind,
		title: String,
		subtitle: String? = nil,
		store: PasskeyStore? = nil
	) {
		self.id = id
		self.kind = kind
		self.title = title
		self.subtitle = subtitle
		self.store = store
	}

	/// Where a passkey is kept, as Chromium recorded the credential (DEV-1487).
	public enum PasskeyStore: String, Equatable, Sendable {
		/// Apple Passwords: iCloud Keychain, through macOS.
		case applePasswords

		/// The profile's own authenticator, in Arx.
		case profile

		/// Elsewhere: a phone, a security key, another password manager.
		case other
	}
}

/// Where a sign-in suggestion comes from, in a list grouped by source (DEV-1487).
public enum BrowserAutofillSource: Equatable, Sendable {
	case applePasswords
	case passkeys
	case saved
	case typed
	case listed
}

/// A Settings list a Manage suggestion opens.
public enum BrowserAutofillList: Equatable, Sendable {
	case passwords, addresses, cards

	/// Not in Settings: the Passwords app, which the Open Passwords row opens (DEV-1487).
	case passwordsApp
}

/// The suggestions shown for a tab's focused field.
public struct BrowserAutofillSuggestions: Equatable, Sendable {
	public var tabID: Tab.ID
	public var session: UInt64

	/// The field, in the tab's page view, in points from its top left.
	public var field: CGRect
	public var isRightToLeft: Bool

	/// The suggestion the arrow keys chose.
	public var selected: BrowserAutofillItem.ID?
	public var items: [BrowserAutofillItem]

	/// A list Arx's key opened (DEV-1487): below the field, over an extension's list, even where
	/// there's no room below.
	public var staysBelow: Bool

	/// A sign-in list grouped by source (DEV-1487), as the engine built it. Its Open Passwords row
	/// can be turned off, so the rows alone don't say.
	public var isGrouped: Bool

	/// The page asked for a passkey but the engine had no security key or phone flow for it, so the
	/// list has no passkey from another device (DEV-1487).
	public var anotherDeviceWithheld: Bool

	public init(
		tabID: Tab.ID,
		session: UInt64,
		field: CGRect,
		isRightToLeft: Bool,
		selected: BrowserAutofillItem.ID?,
		items: [BrowserAutofillItem],
		staysBelow: Bool = false,
		isGrouped: Bool = false,
		anotherDeviceWithheld: Bool = false
	) {
		self.tabID = tabID
		self.session = session
		self.field = field
		self.isRightToLeft = isRightToLeft
		self.selected = selected
		self.items = items
		self.staysBelow = staysBelow
		self.isGrouped = isGrouped
		self.anotherDeviceWithheld = anotherDeviceWithheld
	}
}

public enum BrowserAutofillEvent: Equatable, Sendable {
	case shown(BrowserAutofillSuggestions)

	/// `open` asks for that Settings list: a Manage suggestion was chosen. `reason` names why the
	/// suggestions went, for diagnostics only (DEV-1487).
	case hidden(Tab.ID, session: UInt64, open: BrowserAutofillList?, reason: String? = nil)
}

/// What the engine asks Arx's sign-in provider (DEV-1487; only Apple Passwords experiment builds
/// register one). Never a password or a field's value, except what the person typed into an account
/// field.
public enum BrowserSignInEvent: Equatable, Sendable {
	public enum Field: Equatable, Sendable {
		case username, password

		/// A sign-up or change-password form's new password, with the field's `maxlength` when the
		/// page set one (DEV-1496). Asked about only after ``BrowserEngineClient/setSignInFieldKinds``.
		case newPassword(maxLength: Int?)

		/// A field marked `autocomplete="one-time-code"` (DEV-1494). Likewise.
		case oneTimeCode
	}

	/// A sign-in field Chromium's password manager recognized, in any frame of an ordinary tab, was
	/// clicked or typed in. `site` is the host of the frame its form is in; `typed`, what an account
	/// field holds (nil for any other field).
	case ask(Tab.ID, request: UInt64, site: String, field: Field, typed: String?)

	/// A sign-in form's password field took focus, the page's own focus included. The engine shows
	/// no rows for it; Arx may fill the account picked on the flow's previous step.
	case focused(Tab.ID, request: UInt64, site: String)

	/// The person picked one of the rows answered for the request.
	case picked(Tab.ID, request: UInt64, row: UInt32)

	/// Where an extension owns the request's sign-in field (DEV-1487): Arx's key shows at the
	/// field, in the tab's page view, in points from its top left; nil takes it away (the field
	/// moved, lost focus or went).
	case key(Tab.ID, request: UInt64, field: CGRect?, isRightToLeft: Bool, reason: String? = nil)

	/// A click on Arx's key found the engine's state off: the engine's reason name, for the log.
	case keyClicked(Tab.ID, request: UInt64, reason: String)

	/// How asking the engine again for the request's field went: its reason name, for the log.
	case refreshed(Tab.ID, request: UInt64, reason: String)
}

/// A row Arx's sign-in provider answers with: an account by name, or one to pair.
public struct BrowserSignInRow: Equatable, Sendable {
	public var id: UInt32
	public var title: String
	public var subtitle: String?

	/// At the very top of the list, above the passkeys: the pairing row while Arx isn't paired.
	/// Such rows lead the answer.
	public var isFirst: Bool

	public init(
		id: UInt32,
		title: String,
		subtitle: String? = nil,
		isFirst: Bool = false
	) {
		self.id = id
		self.title = title
		self.subtitle = subtitle
		self.isFirst = isFirst
	}
}

/// When a fill asks for Touch ID or the login password first.
public enum BrowserAutofillAuthentication: Equatable, Sendable {
	/// Passwords and cards ask.
	case ask

	/// Passwords fill at once; cards still ask.
	case fillPasswordsWithoutAsking
}

// MARK: - Settings › Autofill (DEV-893)

/// A saved address in one ordinary profile.
public struct BrowserAutofillAddress: Equatable, Identifiable, Sendable {
	/// Empty for a new address.
	public var id: String
	public var name: String
	public var organization: String
	public var street: String
	public var city: String
	public var state: String
	public var zip: String

	/// A two-letter country code, or empty.
	public var country: String
	public var phone: String
	public var email: String

	public init(
		id: String = "",
		name: String = "",
		organization: String = "",
		street: String = "",
		city: String = "",
		state: String = "",
		zip: String = "",
		country: String = "",
		phone: String = "",
		email: String = ""
	) {
		self.id = id
		self.name = name
		self.organization = organization
		self.street = street
		self.city = city
		self.state = state
		self.zip = zip
		self.country = country
		self.phone = phone
		self.email = email
	}
}

/// A saved payment card by what its face shows in a list; the engine keeps its number.
public struct BrowserAutofillCard: Equatable, Identifiable, Sendable {
	public var id: String
	public var name: String
	public var network: String
	public var lastFour: String
	public var month: Int
	public var year: Int
	public var nickname: String

	public init(
		id: String,
		name: String,
		network: String,
		lastFour: String,
		month: Int,
		year: Int,
		nickname: String = ""
	) {
		self.id = id
		self.name = name
		self.network = network
		self.lastFour = lastFour
		self.month = month
		self.year = year
		self.nickname = nickname
	}
}

/// A new or edited card. Its number is in the lent field, never here.
public struct BrowserAutofillCardEdit: Equatable, Sendable {
	public var profileID: Profile.ID

	/// Nil for a new card.
	public var id: String?
	public var name: String
	public var nickname: String
	public var month: Int
	public var year: Int

	/// The field holding the number; nil or empty keeps an edited card's number.
	public var numberField: BrowserPasswordFieldID?

	public init(
		profileID: Profile.ID,
		id: String?,
		name: String,
		nickname: String,
		month: Int,
		year: Int,
		numberField: BrowserPasswordFieldID?
	) {
		self.profileID = profileID
		self.id = id
		self.name = name
		self.nickname = nickname
		self.month = month
		self.year = year
		self.numberField = numberField
	}
}

public struct BrowserAutofillListing: Equatable, Sendable {
	public var addresses: [BrowserAutofillAddress]
	public var cards: [BrowserAutofillCard]

	public init(
		addresses: [BrowserAutofillAddress] = [],
		cards: [BrowserAutofillCard] = []
	) {
		self.addresses = addresses
		self.cards = cards
	}
}

public enum BrowserAutofillDataFailure: Error, Equatable, Sendable {
	case unavailable

	/// Empty or malformed fields, or a card number that isn't valid.
	case invalid
	case notFound
	case busy

	/// Fill addresses or Fill payment cards is off, so that kind can't be added or edited.
	case disabled
}

extension BrowserEngineClient {
	public typealias AutofillListingRequest = @MainActor @Sendable (
		Profile.ID
	) async throws(BrowserAutofillDataFailure) -> BrowserAutofillListing

	public typealias SaveAutofillAddress = @MainActor @Sendable (
		Profile.ID,
		BrowserAutofillAddress
	) async throws(BrowserAutofillDataFailure) -> BrowserAutofillListing

	public typealias SaveAutofillCard = @MainActor @Sendable (
		BrowserAutofillCardEdit
	) async throws(BrowserAutofillDataFailure) -> BrowserAutofillListing

	public typealias RemoveAutofillData = @MainActor @Sendable (
		Profile.ID,
		_ id: String
	) async throws(BrowserAutofillDataFailure) -> BrowserAutofillListing
}
