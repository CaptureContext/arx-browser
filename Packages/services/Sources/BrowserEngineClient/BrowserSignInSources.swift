import BrowserCore
import _Dependencies
import Foundation

/// What Arx's autofill list offers in sign-in fields (DEV-1492): Settings › General › Autofill ›
/// Autofill, and each profile's own choice.
///
/// Adding a source is a new case here and its arm in ``engineSuggestions``. Rows the engine never
/// sees, such as the logins the app reads from Apple Passwords (`applePasswords`, DEV-1487, only in
/// experiment builds), go by ``SignInSettings/autofill(for:)`` for the field's profile. A choice a
/// build doesn't know, such as `applePasswords` saved by an experiment build, reads as the default.
public enum AutofillSource: String, CaseIterable, Codable, Equatable, Sendable {
	/// Passkeys and the profile's saved passwords together. When an extension has taken over the
	/// profile's passwords (Apple's iCloud Passwords, once paired), sign-in fields are left to it.
	///
	/// In experiment builds (DEV-1487) Auto also offers Apple Passwords: the row to pair at the top
	/// of the list until Arx is paired with the Passwords helper, then its logins below the
	/// passkeys. Passwords saved in the profile and text typed before are rows to open below them,
	/// unless there's nothing above, and the list ends with the passkey from another device.
	case auto

	/// Only the passwords saved in the profile.
	case chromium

	/// Sign-in fields are left to Apple's iCloud Passwords extension; Settings offers to install it
	/// in a profile that doesn't have it.
	case iCloudPasswords

	/// Only passkeys, from where the Passkeys setting sends them.
	case passkeys

	#if APPLE_PASSWORDS_EXPERIMENT
	/// Only logins from Apple Passwords, which Arx reads through Apple's Passwords helper and shows
	/// as rows of its own (DEV-1487, experiment builds only). The engine's list keeps nothing in a
	/// sign-in field: no saved passwords, no passkeys, no text typed before (which it still
	/// records). Picking the pairing row pairs Arx with the helper.
	case applePasswords

	/// Every source, asked each time (DEV-1487, experiment builds only): a sign-in field's list
	/// opens on where its suggestions come from (Apple Passwords, passkeys, saved in Arx, typed
	/// before), one row each, and choosing one shows its suggestions. Nothing fills until one of
	/// those is chosen. Not paired, Apple Passwords opens to the row to pair.
	case alwaysAsk
	#endif

	public static let `default`: Self = .auto

	/// The rows the engine's list keeps in a sign-in field.
	public var engineSuggestions: BrowserSignInSuggestions {
		switch self {
		#if APPLE_PASSWORDS_EXPERIMENT
		case .auto: [.passwords, .passkeys, .passwordsLast, .otherSourcesBelow, .keyButton]
		case .applePasswords: [.providerOnly]
		case .alwaysAsk: [.passwords, .passkeys, .sourcesFirst, .keyButton]
		#else
		case .auto: [.passwords, .passkeys]
		#endif
		case .chromium: [.passwords]
		#if APPLE_PASSWORDS_EXPERIMENT
		// Nothing of Arx's shows by itself; Arx's key at the field opens Auto's list (DEV-1487).
		case .iCloudPasswords: [.keyButton]
		#else
		case .iCloudPasswords: []
		#endif
		case .passkeys: [.passkeys]
		}
	}

	#if APPLE_PASSWORDS_EXPERIMENT
	/// Whether the app's own Apple Passwords rows show in the field (DEV-1487): its accounts once
	/// Arx is paired with the helper, and the row to pair until then, at the top of the list. Max:
	/// Auto offers to pair too, in experiment builds.
	public var offersApplePasswords: Bool {
		switch self {
		case .applePasswords, .auto, .alwaysAsk: true
		case .chromium, .iCloudPasswords, .passkeys: false
		}
	}
	#endif
}

/// Rows of the engine's autofill list in a sign-in field (DEV-1492).
public struct BrowserSignInSuggestions: OptionSet, Hashable, Sendable {
	public let rawValue: UInt32

	public init(rawValue: UInt32) {
		self.rawValue = rawValue
	}

	/// The profile's saved passwords, with the row that manages them.
	public static let passwords = Self(rawValue: 1 << 0)

	/// Passkeys for the page's request.
	public static let passkeys = Self(rawValue: 1 << 1)

	/// Saved passwords below every other row.
	public static let passwordsLast = Self(rawValue: 1 << 2)

	/// Only Arx's own rows from its sign-in provider (DEV-1487, Apple Passwords): the engine's own
	/// suggestions, typed text included, stay out of sign-in fields, though the engine still
	/// records what's typed.
	public static let providerOnly = Self(rawValue: 1 << 3)

	/// A sign-in field's list opens on its sources, one row each; choosing one shows its rows, and
	/// nothing fills until one of those is chosen (DEV-1487, "Always ask").
	public static let sourcesFirst = Self(rawValue: 1 << 4)

	/// A sign-in field's list shows passkeys and Apple Passwords as results, then the other
	/// sources below them, one row each to open, and the passkey from another device (DEV-1487,
	/// Auto in experiment builds).
	public static let otherSourcesBelow = Self(rawValue: 1 << 5)

	/// Where an extension took over the profile's passwords (Apple's iCloud Passwords), a sign-in
	/// field shows Arx's key, which opens Arx's list below the field, over the extension's own
	/// (DEV-1487).
	public static let keyButton = Self(rawValue: 1 << 6)
}

/// One profile's sign-in route, as the engine takes it.
public struct BrowserSignInRoute: Equatable, Sendable {
	public var passkeys: PasskeySource
	public var suggestions: BrowserSignInSuggestions

	public init(
		passkeys: PasskeySource,
		suggestions: BrowserSignInSuggestions
	) {
		self.passkeys = passkeys
		self.suggestions = suggestions
	}
}

/// The profiles that chose differently from the app (DEV-1492). Kept on this Mac only: the
/// stores they pick from are this Mac's (a profile's saved passwords) or the Mac account's
/// (Apple Passwords), and an override never moves a credential between profiles.
public struct SignInOverrides: Equatable, Sendable {
	/// One profile's choices; nil follows the app-wide one.
	public struct Override: Codable, Equatable, Sendable {
		public var autofill: AutofillSource?
		public var passkeys: PasskeySource?

		public init(
			autofill: AutofillSource? = nil,
			passkeys: PasskeySource? = nil
		) {
			self.autofill = autofill
			self.passkeys = passkeys
		}

		public var isEmpty: Bool { autofill == nil && passkeys == nil }
	}

	public private(set) var profiles: [Profile.ID: Override]

	public init(profiles: [Profile.ID: Override] = [:]) {
		self.profiles = profiles.filter { !$0.value.isEmpty }
	}

	public subscript(profileID: Profile.ID) -> Override {
		get { profiles[profileID] ?? .init() }
		set { profiles[profileID] = newValue.isEmpty ? nil : newValue }
	}
}

extension SignInOverrides: RawRepresentable {
	private struct Entry: Codable {
		var profile: Profile.ID
		var autofill: AutofillSource?
		var passkeys: PasskeySource?
	}

	/// JSON, for user defaults. Anything unreadable starts over with no overrides; a choice this
	/// build doesn't know (one the experiment branch added) is dropped, so the profile follows the
	/// app-wide choice.
	public init?(rawValue: String) {
		guard let entries = try? JSONDecoder().decode([LenientEntry].self, from: Data(rawValue.utf8))
		else { return nil }

		var profiles: [Profile.ID: Override] = [:]
		for entry in entries {
			profiles[entry.profile] = .init(autofill: entry.autofill, passkeys: entry.passkeys)
		}
		self.init(profiles: profiles)
	}

	public var rawValue: String {
		let entries = profiles
			.sorted { $0.key.rawValue.uuidString < $1.key.rawValue.uuidString }
			.map { Entry(profile: $0.key, autofill: $0.value.autofill, passkeys: $0.value.passkeys) }
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		let data = (try? encoder.encode(entries)) ?? Data()
		return String(decoding: data, as: UTF8.self)
	}

	/// By the overrides, never by `rawValue`.
	public static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.profiles == rhs.profiles
	}

	private struct LenientEntry: Decodable {
		var profile: Profile.ID
		var autofill: AutofillSource?
		var passkeys: PasskeySource?

		private enum CodingKeys: String, CodingKey {
			case profile, autofill, passkeys
		}

		init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			profile = try container.decode(Profile.ID.self, forKey: .profile)
			autofill = (try? container.decodeIfPresent(String.self, forKey: .autofill)).flatMap(AutofillSource.init(rawValue:))
			passkeys = (try? container.decodeIfPresent(String.self, forKey: .passkeys)).flatMap(PasskeySource.init(rawValue:))
		}
	}
}

/// The Autofill and Passkeys settings together: the app-wide choices and each profile's own.
public struct SignInSettings: Equatable, Sendable {
	public var autofill: AutofillSource
	public var passkeys: PasskeySource
	public var overrides: SignInOverrides

	public init(
		autofill: AutofillSource = .default,
		passkeys: PasskeySource = .default,
		overrides: SignInOverrides = .init()
	) {
		self.autofill = autofill
		self.passkeys = passkeys
		self.overrides = overrides
	}

	/// What the profile's sign-in fields offer: its own choice, or the app's.
	public func autofill(for profileID: Profile.ID) -> AutofillSource {
		overrides[profileID].autofill ?? autofill
	}

	/// Where the profile's passkey requests go: its own choice, or the app's.
	public func passkeys(for profileID: Profile.ID) -> PasskeySource {
		overrides[profileID].passkeys ?? passkeys
	}

	/// The route for profiles without a choice of their own.
	public var fallbackRoute: BrowserSignInRoute {
		.init(passkeys: passkeys, suggestions: autofill.engineSuggestions)
	}

	public func route(for profileID: Profile.ID) -> BrowserSignInRoute {
		.init(passkeys: passkeys(for: profileID), suggestions: autofill(for: profileID).engineSuggestions)
	}

	/// The routes of the profiles that chose differently from the app.
	public var profileRoutes: [Profile.ID: BrowserSignInRoute] {
		Dictionary(uniqueKeysWithValues: overrides.profiles.keys.map { ($0, route(for: $0)) })
	}
}

extension BrowserExtension {
	/// Apple's iCloud Passwords on the Chrome Web Store.
	public static let iCloudPasswordsID = "pejdijmoenmkgeppbflobdenhhabjlaj"

	/// Its store page, where Add to Chrome opens the install review in the page's profile.
	public static let iCloudPasswordsStoreURL = URL(
		string: "https://chromewebstore.google.com/detail/pejdijmoenmkgeppbflobdenhhabjlaj"
	)!
}

/// Hands each profile's sign-in route to the engine (DEV-1492). Unavailable by default.
public struct BrowserSignInRoutesClient: Sendable {
	/// Replaces every route: the one for profiles not listed, and each listed profile's.
	public var apply: @MainActor @Sendable (_ fallback: BrowserSignInRoute, _ profiles: [Profile.ID: BrowserSignInRoute]) -> Void

	public init(
		apply: @escaping @MainActor @Sendable (BrowserSignInRoute, [Profile.ID: BrowserSignInRoute]) -> Void = { _, _ in }
	) {
		self.apply = apply
	}
}

extension BrowserSignInRoutesClient: DependencyKey {
	public static var liveValue: Self { .init() }
	public static var testValue: Self { .init() }
}

extension DependencyValues {
	public var signInRoutes: BrowserSignInRoutesClient {
		get { self[BrowserSignInRoutesClient.self] }
		set { self[BrowserSignInRoutesClient.self] = newValue }
	}
}
