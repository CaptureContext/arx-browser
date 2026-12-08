import AppUI
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

extension SharedKey where Self == AppStorageKey<PasskeySource>.Default {
	/// Settings › Privacy › Passkeys (DEV-1488): where a website's passkey requests go. App-wide:
	/// Apple Passwords is one store for the Mac account, and the choice picks a route, not a
	/// profile's data. AppFeature hands it to the engine at launch and on every change.
	public static var passkeySource: Self {
		Self[.appStorage("passkeySource"), default: .default]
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
