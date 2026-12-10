import AppUI
import BrowserCore
import BrowserEngineClient
import ComposableArchitecture
import Foundation
import Testing
@testable import SettingsFeature

/// DEV-1487: the Passwords and Passkeys pages, under General and each profile.
@MainActor
internal struct SignInSourcesPageTests {
	@Test
	internal func aProfilesPageOpensOverItsProfileAndNeedsOne() async {
		let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
		store.exhaustivity = .off

		#expect(SettingsPage.profileSignIn.parent == .profile)
		#expect(SettingsPage.profileSignIn.category == .profiles)
		#expect(SettingsPage.signInSources.category == .general)
		#expect(!SettingsPage.profileSignIn.isSearchable)
		#expect(SettingsPage.signInSources.access == .user)
		#expect(SettingsPage.profileSignIn.access == .user)

		await store.send(.ui(.pagePresented(.profileSignIn))) {
			$0.page = .profile
		}
		await store.send(.ui(.pagePresented(.signInSources))) {
			$0.page = .signInSources
		}
	}

	@Test
	internal func draggingASourcePutsItWhereTheOtherWas() {
		let order: [SignInSource] = [.passkeys, .applePasswords, .saved, .typed, .listed]
		#expect(SettingsSignInSourcesPage.moving(.typed, to: .passkeys, in: order) == [.typed, .passkeys, .applePasswords, .saved, .listed])
		#expect(SettingsSignInSourcesPage.moving(.passkeys, to: .saved, in: order) == [.applePasswords, .saved, .passkeys, .typed, .listed])
		#expect(SettingsSignInSourcesPage.moving(.saved, to: .saved, in: order) == order)
	}

	/// Max: Settings opens on Arx, the sidebar's first pane.
	@Test
	internal func settingsOpensOnArx() {
		#expect(SettingsFeature.State().category == .arx)
		#expect(SettingsCategory.available.first == .arx)
	}

	#if APPLE_PASSWORDS_EXPERIMENT
	/// Max (DEV-1487): Arx's icon means Chromium's own store. Passkeys go to Apple Passwords unless the
	/// profile's passkey requests go to Chromium.
	@Test
	internal func eachSourcesIconNamesItsStore() {
		#expect(SignInSource.applePasswords.icon(passkeys: .alwaysAsk) == .passwords)
		#expect(SignInSource.passkeys.icon(passkeys: .alwaysAsk) == .passwordsPasskey)
		#expect(SignInSource.passkeys.icon(passkeys: .applePasswords) == .passwordsPasskey)
		#expect(SignInSource.passkeys.icon(passkeys: .chromium) == .arxPasskey)
		#expect(SignInSource.saved.icon(passkeys: .alwaysAsk) == .arx)
		#expect(SignInSource.typed.icon(passkeys: .alwaysAsk) == .arxUsed)
		#expect(SignInSource.listed.icon(passkeys: .alwaysAsk) == nil)
	}
	#endif
}
