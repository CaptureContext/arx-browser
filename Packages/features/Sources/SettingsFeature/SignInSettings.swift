import AppUI
import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

extension SharedKey where Self == AppStorageKey<AutofillSource>.Default {
	/// Settings › General › Autofill › Autofill (DEV-1492): what sign-in fields offer, for profiles
	/// without a choice of their own.
	public static var autofillSource: Self {
		Self[.appStorage("autofillSource"), default: .default]
	}
}

extension SharedKey where Self == AppStorageKey<PasskeySource>.Default {
	/// Settings › General › Autofill › Passkeys (DEV-1488, moved from Privacy by DEV-1492): where a
	/// website's passkey requests go, for profiles without a choice of their own.
	public static var passkeySource: Self {
		Self[.appStorage("passkeySource"), default: .default]
	}
}

extension SharedKey where Self == AppStorageKey<SignInOverrides>.Default {
	/// Each profile's own Autofill and Passkeys choices (DEV-1492), from Settings › Profiles. Kept on
	/// this Mac, like the stores they pick from.
	public static var signInOverrides: Self {
		Self[.appStorage("signInOverrides"), default: .init()]
	}
}

/// The sources profiles follow until they're given their own (DEV-1487), as user defaults keep
/// them: JSON, or nothing for the app-wide preset's.
public struct SignInDefaultSources: Equatable, RawRepresentable, Sendable {
	public var sources: SignInSources?

	public init(_ sources: SignInSources? = nil) {
		self.sources = sources
	}

	/// Anything unreadable reads as not set.
	public init?(rawValue: String) {
		sources = try? JSONDecoder().decode(SignInSources.self, from: Data(rawValue.utf8))
	}

	public var rawValue: String {
		let encoder: JSONEncoder = .init()
		encoder.outputFormatting = .sortedKeys
		guard let sources, let data = try? encoder.encode(sources) else { return "" }
		return String(decoding: data, as: UTF8.self)
	}

	/// By the sources, not the saved text: the standard library's `==` for raw-representable types
	/// compares raw values, and JSON keeps neither its keys' nor a set's order, so the same sources
	/// could read as a change.
	public static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.sources == rhs.sources
	}
}

extension SharedKey where Self == AppStorageKey<SignInDefaultSources>.Default {
	/// Settings › General › Autofill › Passwords and Passkeys (DEV-1487): what profiles follow
	/// until they're given sources of their own, and what new profiles start with.
	public static var signInDefaultSources: Self {
		Self[.appStorage("signInDefaultSources"), default: .init()]
	}
}

extension SignInSettings {
	/// The saved choices, as the engine's routes are made from them.
	public static var saved: Self {
		@Shared(.autofillSource) var autofill: AutofillSource
		@Shared(.passkeySource) var passkeys: PasskeySource
		@Shared(.signInOverrides) var overrides: SignInOverrides
		@Shared(.signInDefaultSources) var defaultSources: SignInDefaultSources
		return .init(autofill: autofill, passkeys: passkeys, overrides: overrides, defaultSources: defaultSources.sources)
	}
}

extension SignInSource {
	/// The source's name in Settings.
	public var title: String {
		switch self {
		case .applePasswords: String.localized(.appUI.autofill.sourceApplePasswords)
		case .passkeys: String.localized(.appUI.autofill.sourcePasskeys)
		case .saved: String.localized(.appUI.autofill.sourceSaved)
		case .typed: String.localized(.appUI.autofill.sourceTyped)
		case .listed: String.localized(.appUI.autofill.sourceListed)
		}
	}

	/// Max's icon for the source in Settings (DEV-1487, Figma "Icons"): Arx's icon only for
	/// Chromium's own stores. Passkeys take the Passwords app's unless the profile's passkeys come
	/// from its own authenticator (`passkeys` is Chromium). The page's own list has none in his set.
	public func icon(passkeys: PasskeySource) -> SignInIcon? {
		switch self {
		case .applePasswords: .passwords
		case .passkeys: passkeys == .chromium ? .arxPasskey : .passwordsPasskey
		case .saved: .arx
		case .typed: .arxUsed
		case .listed: nil
		}
	}

	/// The source's symbol in Settings, as the autofill list draws it.
	public var symbol: String {
		switch self {
		case .applePasswords: "key.shield.fill"
		case .passkeys: "person.badge.key.fill"
		case .saved: "key.fill"
		case .typed: "clock"
		case .listed: "list.bullet"
		}
	}
}

extension TypedLimit {
	/// The limit's name in Settings' menu.
	public var title: String {
		switch self {
		case .all: String.localized(.appUI.settings.signInSources.typedAll)
		default: rawValue.formatted()
		}
	}
}

extension BrowserSignInRoutesClient {
	/// Hands the saved choices to the engine: at launch and after each change in Settings.
	@MainActor
	public func apply(_ settings: SignInSettings) {
		apply(settings.fallbackRoute, settings.profileRoutes)
	}
}

extension AutofillSource {
	/// The choice's name in Settings.
	public var title: String {
		switch self {
		case .auto: String.localized(.appUI.settings.autofillSource.auto)
		case .chromium: String.localized(.appUI.settings.autofillSource.chromium)
		case .iCloudPasswords: String.localized(.appUI.settings.autofillSource.iCloudPasswords)
		case .passkeys: String.localized(.appUI.settings.autofillSource.passkeys)
		#if APPLE_PASSWORDS_EXPERIMENT
		case .applePasswords: String.localized(.appUI.settings.autofillSource.applePasswords)
		case .alwaysAsk: String.localized(.appUI.settings.autofillSource.alwaysAsk)
		#endif
		}
	}
}

extension PasskeySource {
	/// The choice's name in Settings.
	public var title: String {
		switch self {
		case .alwaysAsk: String.localized(.appUI.settings.passkeySource.alwaysAsk)
		case .applePasswords: String.localized(.appUI.settings.passkeySource.applePasswords)
		case .chromium: String.localized(.appUI.settings.passkeySource.chromium)
		}
	}
}
