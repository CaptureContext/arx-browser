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
	#endif

	/// Every source, asked each time (DEV-1487): a sign-in field's list opens on where its
	/// suggestions come from (passkeys, saved in Arx, typed before; Apple Passwords in experiment
	/// builds), one row each, and choosing one shows its suggestions. Nothing fills until one of
	/// those is chosen.
	case alwaysAsk

	public static let `default`: Self = .auto

	/// The rows the engine's list keeps in a sign-in field.
	public var engineSuggestions: BrowserSignInSuggestions {
		switch self {
		case .auto: [.passwords, .passkeys, .passwordsLast, .otherSourcesBelow, .keyButton]
		#if APPLE_PASSWORDS_EXPERIMENT
		case .applePasswords: [.providerOnly]
		#endif
		case .alwaysAsk: [.passwords, .passkeys, .sourcesFirst, .keyButton]
		case .chromium: [.passwords]
		// Nothing of Arx's shows by itself; Arx's key at the field opens Auto's list (DEV-1487).
		case .iCloudPasswords: [.keyButton]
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

/// Where a sign-in field's suggestions come from (DEV-1487, Max's settings): each can be switched
/// off, and the list shows them in the person's order.
public enum SignInSource: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
	/// Logins from Apple Passwords, read through Apple's Passwords helper (experiment builds).
	case applePasswords

	/// Passkeys for the page's request.
	case passkeys

	/// The passwords saved in the profile.
	case saved

	/// What was typed into fields like it before.
	case typed

	/// The page's own list for the field (`<datalist>`).
	case listed

	/// The sources this build offers: Apple Passwords only in experiment builds.
	public static var offered: [Self] {
		allCases.filter { $0 != .applePasswords || isApplePasswordsBuild }
	}

	/// Whether this build offers the Apple Passwords source (the DEV-1487 experiment).
	public static var isApplePasswordsBuild: Bool {
		#if APPLE_PASSWORDS_EXPERIMENT
		// Apple Passwords, read through the Passwords helper.
		true
		#else
		false
		#endif
	}

	/// Its slot number in the engine's route, from 1.
	internal var engineID: UInt32 {
		switch self {
		case .applePasswords: 1
		case .passkeys: 2
		case .saved: 3
		case .typed: 4
		case .listed: 5
		}
	}
}

/// How many "typed before" rows a sign-in field's list shows (Max: a menu of 0 to 5, then All).
public enum TypedLimit: Int, CaseIterable, Codable, Equatable, Sendable {
	case none = 0
	case one = 1
	case two = 2
	case three = 3
	case four = 4
	case five = 5
	case all = -1

	/// Nil for all.
	public var count: Int? { self == .all ? nil : rawValue }

	/// The menu's order.
	public static let menu: [Self] = [.none, .one, .two, .three, .four, .five, .all]

	/// Its code in the engine's route; 0, which an engine reads as all, is All. Two and four came
	/// after the first codes, so those keep their meaning.
	internal var engineCode: UInt32 {
		switch self {
		case .all: 0
		case .none: 1
		case .one: 2
		case .three: 3
		case .five: 4
		case .two: 5
		case .four: 6
		}
	}
}

/// One profile's sign-in sources (DEV-1487, Max's settings page): which are on, their order, how
/// many typed-before rows show, and whether the list asks which source first. Replaces the
/// Autofill presets, which read into it (``init(_:)``).
public struct SignInSources: Codable, Equatable, Sendable {
	/// Every offered source, in the person's order, on or off.
	public var order: [SignInSource]
	public var enabled: Set<SignInSource>
	public var typedLimit: TypedLimit

	/// The list opens on the sources, one row each, and nothing fills until one is chosen (the
	/// former "Always ask").
	public var asksFirst: Bool

	/// The list's footer rows (DEV-1487, Max): the passkey from another device, Manage Passwords
	/// (which also needs Saved in Arx on) and the row that opens the Passwords app. Manage is off
	/// by default, the others on.
	public var showsOpenPasswords: Bool
	public var showsAnotherDevice: Bool
	public var showsManagePasswords: Bool

	public init(
		order: [SignInSource] = SignInSources.defaultOrder,
		enabled: Set<SignInSource>,
		typedLimit: TypedLimit = SignInSources.defaultTypedLimit,
		asksFirst: Bool = false,
		showsOpenPasswords: Bool = true,
		showsAnotherDevice: Bool = true,
		showsManagePasswords: Bool = SignInSources.defaultShowsManagePasswords
	) {
		self.order = order
		self.enabled = enabled
		self.typedLimit = typedLimit
		self.asksFirst = asksFirst
		self.showsOpenPasswords = showsOpenPasswords
		self.showsAnotherDevice = showsAnotherDevice
		self.showsManagePasswords = showsManagePasswords
		normalize()
	}

	private enum CodingKeys: String, CodingKey {
		case order, enabled, typedLimit, asksFirst, showsOpenPasswords, showsAnotherDevice, showsManagePasswords
	}

	/// Sources saved before a setting existed read it as its default.
	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.init(
			order: try container.decode([SignInSource].self, forKey: .order),
			enabled: try container.decode(Set<SignInSource>.self, forKey: .enabled),
			typedLimit: try container.decodeIfPresent(TypedLimit.self, forKey: .typedLimit) ?? Self.defaultTypedLimit,
			asksFirst: try container.decodeIfPresent(Bool.self, forKey: .asksFirst) ?? false,
			showsOpenPasswords: try container.decodeIfPresent(Bool.self, forKey: .showsOpenPasswords) ?? true,
			showsAnotherDevice: try container.decodeIfPresent(Bool.self, forKey: .showsAnotherDevice) ?? true,
			showsManagePasswords: try container.decodeIfPresent(Bool.self, forKey: .showsManagePasswords)
				?? Self.defaultShowsManagePasswords
		)
	}

	/// Max's defaults (DEV-1487, 10 December): what was typed before first, then passkeys, Apple
	/// Passwords (experiment builds), the profile's saved passwords and the page's list.
	public static let defaultOrder: [SignInSource] = [.typed, .passkeys, .applePasswords, .saved, .listed]

	/// One typed-before suggestion (Max's defaults).
	public static let defaultTypedLimit: TypedLimit = .one

	/// Manage Passwords is off at the end of the list (Max's defaults); Passkey from Another Device
	/// and Open Passwords are on.
	public static let defaultShowsManagePasswords: Bool = false

	/// Auto's sources: everything this build offers.
	public static var `default`: Self { .init(AutofillSource.default) }

	/// A preset's sources (the migration from DEV-1492's choices).
	///
	/// - Auto: every source; "iCloud Passwords" the same, shown only behind Arx's key where the
	///   extension owns the field (the extension owning it is a state now, not a choice).
	/// - Chromium: the saved passwords, typed before and the page's list.
	/// - Passkeys: passkeys alone.
	/// - Apple Passwords (experiment): Apple Passwords alone.
	/// - Always Ask (experiment): Auto's, asking which source first.
	public init(_ preset: AutofillSource) {
		let everything: Set<SignInSource> = Set(SignInSource.offered)
		switch preset {
		case .auto, .iCloudPasswords:
			self.init(enabled: everything)
		case .chromium:
			self.init(enabled: [.saved, .typed, .listed])
		case .passkeys:
			self.init(enabled: [.passkeys])
		#if APPLE_PASSWORDS_EXPERIMENT
		case .applePasswords:
			self.init(enabled: [.applePasswords])
		#endif
		case .alwaysAsk:
			self.init(enabled: everything, asksFirst: true)
		}
	}

	/// The order with every offered source once, in the person's order first: one this build
	/// doesn't offer (Apple Passwords outside experiment builds) is kept where it was, so a saved
	/// order survives a build switch, but it's never on.
	private mutating func normalize() {
		var seen: Set<SignInSource> = []
		order = order.filter { seen.insert($0).inserted }
		for source in Self.defaultOrder where !seen.contains(source) { order.append(source) }
	}

	/// The offered sources, in order.
	public var offeredOrder: [SignInSource] {
		order.filter(SignInSource.offered.contains)
	}

	/// Whether the source is on in this build.
	public func isOn(_ source: SignInSource) -> Bool {
		enabled.contains(source) && SignInSource.offered.contains(source)
	}

	/// Whether Arx's own Apple Passwords rows show: its accounts once paired, the row to pair
	/// until then (DEV-1487).
	public var offersApplePasswords: Bool { isOn(.applePasswords) }

	/// Nothing of Arx's: sign-in fields are left to the extension, or to nothing.
	public var isEmpty: Bool { !SignInSource.offered.contains(where: isOn) }

	/// The engine's route bits.
	public var engineSuggestions: BrowserSignInSuggestions {
		var suggestions: BrowserSignInSuggestions = []
		if isOn(.saved) { suggestions.insert(.passwords) }
		if isOn(.passkeys) { suggestions.insert(.passkeys) }
		if !isOn(.typed) { suggestions.insert(.hidesTyped) }
		if !isOn(.listed) { suggestions.insert(.hidesListed) }
		// Grouping, ask-first and Arx's key are regular features (Max, DEV-1487); only the Apple
		// Passwords source and its Open Passwords row are the experiment's.
		let own: Set<SignInSource> = Set(SignInSource.offered.filter(isOn))
		if own == [.applePasswords] { suggestions.insert(.providerOnly) }
		if asksFirst {
			suggestions.insert(.sourcesFirst)
		} else if !own.isEmpty {
			suggestions.insert(.otherSourcesBelow)
		}
		if let apple = offeredOrder.firstIndex(of: .applePasswords),
		   let saved = offeredOrder.firstIndex(of: .saved),
		   saved > apple {
			suggestions.insert(.passwordsLast)
		}
		if !own.isEmpty { suggestions.insert(.keyButton) }
		// The row only opens the Passwords app, which ships with macOS: a regular feature (Max).
		if !showsOpenPasswords { suggestions.insert(.hidesOpenPasswords) }
		if !showsAnotherDevice { suggestions.insert(.hidesAnotherDevice) }
		if !showsManagePasswords { suggestions.insert(.hidesManagePasswords) }
		suggestions.formUnion(.typedLimit(typedLimit))
		suggestions.formUnion(.order(offeredOrder))
		return suggestions
	}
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

	/// What was typed before stays out of sign-in fields (DEV-1487). Unset shows it, so an engine
	/// route the app hasn't sent yet keeps today's list.
	public static let hidesTyped = Self(rawValue: 1 << 7)

	/// The page's own list stays out of sign-in fields (DEV-1487).
	public static let hidesListed = Self(rawValue: 1 << 8)

	/// The list's footer leaves out the row that opens the Passwords app (DEV-1487).
	public static let hidesOpenPasswords = Self(rawValue: 1 << 27)

	/// The list leaves out Chromium's passkey from another device (DEV-1487).
	public static let hidesAnotherDevice = Self(rawValue: 1 << 28)

	/// The list leaves out Manage Passwords (DEV-1487); turning Saved in Arx off does too.
	public static let hidesManagePasswords = Self(rawValue: 1 << 29)

	/// Bits 9–11: how many typed-before rows show; 0 is all.
	public static func typedLimit(_ limit: TypedLimit) -> Self {
		.init(rawValue: limit.engineCode << 9)
	}

	/// Bits 12–26: the sources' order, five 3-bit slots from the first, each a source's number
	/// from 1; an empty slot ends it. No order keeps the engine's own.
	public static func order(_ sources: [SignInSource]) -> Self {
		var raw: UInt32 = 0
		for (slot, source) in sources.prefix(5).enumerated() {
			raw |= source.engineID << (12 + 3 * UInt32(slot))
		}
		return .init(rawValue: raw)
	}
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
		/// DEV-1492's preset, read for profiles that haven't been given sources yet; never written
		/// by this build, so a build before the sources page still reads its choice.
		public var autofill: AutofillSource?
		public var passkeys: PasskeySource?

		/// The profile's own sources (DEV-1487), once set on its Passwords and Passkeys page.
		public var sources: SignInSources?

		public init(
			autofill: AutofillSource? = nil,
			passkeys: PasskeySource? = nil,
			sources: SignInSources? = nil
		) {
			self.autofill = autofill
			self.passkeys = passkeys
			self.sources = sources
		}

		public var isEmpty: Bool { autofill == nil && passkeys == nil && sources == nil }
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
		var sources: SignInSources?
	}

	/// JSON, for user defaults. Anything unreadable starts over with no overrides; a choice this
	/// build doesn't know (one the experiment branch added) is dropped, so the profile follows the
	/// app-wide choice.
	public init?(rawValue: String) {
		guard let entries = try? JSONDecoder().decode([LenientEntry].self, from: Data(rawValue.utf8))
		else { return nil }

		var profiles: [Profile.ID: Override] = [:]
		for entry in entries {
			profiles[entry.profile] = .init(autofill: entry.autofill, passkeys: entry.passkeys, sources: entry.sources)
		}
		self.init(profiles: profiles)
	}

	public var rawValue: String {
		let entries = profiles
			.sorted { $0.key.rawValue.uuidString < $1.key.rawValue.uuidString }
			.map { Entry(profile: $0.key, autofill: $0.value.autofill, passkeys: $0.value.passkeys, sources: $0.value.sources) }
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
		var sources: SignInSources?

		private enum CodingKeys: String, CodingKey {
			case profile, autofill, passkeys, sources
		}

		init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			profile = try container.decode(Profile.ID.self, forKey: .profile)
			autofill = (try? container.decodeIfPresent(String.self, forKey: .autofill)).flatMap(AutofillSource.init(rawValue:))
			passkeys = (try? container.decodeIfPresent(String.self, forKey: .passkeys)).flatMap(PasskeySource.init(rawValue:))
			sources = try? container.decodeIfPresent(SignInSources.self, forKey: .sources)
		}
	}
}

/// The Autofill and Passkeys settings together: the app-wide choices and each profile's own.
public struct SignInSettings: Equatable, Sendable {
	/// DEV-1492's app-wide preset: what profiles without sources of their own start from until the
	/// default sources are set (``defaultSources``).
	public var autofill: AutofillSource
	public var passkeys: PasskeySource
	public var overrides: SignInOverrides

	/// The sources profiles follow until they're given their own (Settings › General's default
	/// for profiles, DEV-1487). Nil reads the app-wide preset.
	public var defaultSources: SignInSources?

	public init(
		autofill: AutofillSource = .default,
		passkeys: PasskeySource = .default,
		overrides: SignInOverrides = .init(),
		defaultSources: SignInSources? = nil
	) {
		self.autofill = autofill
		self.passkeys = passkeys
		self.overrides = overrides
		self.defaultSources = defaultSources
	}

	/// What profiles without their own sources follow.
	public var fallbackSources: SignInSources {
		defaultSources ?? SignInSources(autofill)
	}

	/// The profile's sources: its own, or its DEV-1492 preset read into sources, or the default.
	public func sources(for profileID: Profile.ID) -> SignInSources {
		let own = overrides[profileID]
		return own.sources ?? own.autofill.map(SignInSources.init) ?? fallbackSources
	}

	/// Whether the profile has sources of its own rather than following the default.
	public func hasOwnSources(_ profileID: Profile.ID) -> Bool {
		let own = overrides[profileID]
		return own.sources != nil || own.autofill != nil
	}

	/// DEV-1492's preset for the profile, for what still reads one.
	public func autofill(for profileID: Profile.ID) -> AutofillSource {
		overrides[profileID].autofill ?? autofill
	}

	/// Where the profile's passkey requests go: its own choice, or the app's.
	public func passkeys(for profileID: Profile.ID) -> PasskeySource {
		overrides[profileID].passkeys ?? passkeys
	}

	/// The route for profiles without a choice of their own.
	public var fallbackRoute: BrowserSignInRoute {
		.init(passkeys: passkeys, suggestions: fallbackSources.engineSuggestions)
	}

	public func route(for profileID: Profile.ID) -> BrowserSignInRoute {
		.init(passkeys: passkeys(for: profileID), suggestions: sources(for: profileID).engineSuggestions)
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
