import Foundation

// DEV-1492: each profile's sign-in route, exported outside the ABI table (`sign_in_sources.h`).

internal typealias ChromiumSetSignInRouteFunction = @convention(c) (UnsafePointer<CChar>?, Int32, UInt32) -> Void
internal let ChromiumSetSignInRouteSymbol = "ArxEngineSetSignInRoute"

/// What the autofill list offers in a sign-in field (`arx::SignInSuggestions`).
public struct ChromiumSignInSuggestions: OptionSet, Equatable, Sendable {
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

	/// Only the app's sign-in provider's rows (DEV-1487): Chromium's own suggestions, typed text
	/// included, stay out of sign-in fields. Chromium still records what's typed.
	public static let providerOnly = Self(rawValue: 1 << 3)

	/// A sign-in field's list opens on its sources, one row each, and accepting one shows its rows
	/// (DEV-1487, "Always ask").
	public static let sourcesFirst = Self(rawValue: 1 << 4)

	/// A sign-in field's list shows passkeys and the sign-in provider's rows as results, then the
	/// other sources below them, one row each to open (DEV-1487, Auto in experiment builds).
	public static let otherSourcesBelow = Self(rawValue: 1 << 5)

	/// Where an extension took over the profile's passwords, a sign-in field shows Arx's key, which
	/// opens Arx's list below the field, over the extension's own (DEV-1487).
	public static let keyButton = Self(rawValue: 1 << 6)
}

extension ChromiumRuntime {
	/// Whether the engine takes a route per profile. Without it only the app-wide passkey source
	/// reaches it (`setPasskeySource`), and the autofill list offers everything.
	public var supportsSignInRoutes: Bool { optionalExports.setSignInRoute != nil }

	/// One profile's sign-in route, or with a nil key the default route, which also forgets every
	/// profile's own: send the default first, then each profile that differs. It only sets values,
	/// so it may come before the engine runs; later requests and lists use it.
	public func setSignInRoute(
		profileKey: String?,
		passkeys: ChromiumPasskeySource,
		suggestions: ChromiumSignInSuggestions
	) {
		guard let set = optionalExports.setSignInRoute else { return }

		if let profileKey {
			profileKey.withCString { set($0, passkeys.rawValue, suggestions.rawValue) }
		} else {
			set(nil, passkeys.rawValue, suggestions.rawValue)
		}
	}

}
