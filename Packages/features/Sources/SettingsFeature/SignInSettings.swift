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

extension SignInSettings {
	/// The saved choices, as the engine's routes are made from them.
	public static var saved: Self {
		@Shared(.autofillSource) var autofill: AutofillSource
		@Shared(.passkeySource) var passkeys: PasskeySource
		@Shared(.signInOverrides) var overrides: SignInOverrides
		return .init(autofill: autofill, passkeys: passkeys, overrides: overrides)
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
