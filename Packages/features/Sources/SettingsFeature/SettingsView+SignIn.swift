import AppKit
import AppUI
import BrowserCore
import BrowserEngineClient
import SwiftUI
import _ComposableArchitecture

extension SettingsFeature.State {
	/// Whether the profile has Apple's iCloud Passwords, when Settings has read its extensions; nil
	/// when it hasn't. The Extensions sheet's inventory answers for its own profile; otherwise the
	/// read the sign-in rows ask for (DEV-1489).
	internal func hasICloudPasswords(_ profileID: Profile.ID) -> Bool? {
		if let inventory = extensions.inventory, inventory.profileID == profileID {
			return inventory.extensions.contains { $0.id == BrowserExtension.iCloudPasswordsID }
		}
		return iCloudPasswordsInstalled[profileID]
	}

	/// The profile's extensions as Settings knows them for the iCloud Passwords switch: the newer of
	/// the Extensions sheet's inventory and the page's own read (DEV-1487).
	internal func iCloudPasswordsInventory(_ profileID: Profile.ID) -> BrowserExtensionInventory? {
		let sheet = extensions.inventory.flatMap { $0.profileID == profileID ? $0 : nil }
		let own = iCloudPasswordsInventories[profileID]
		guard let sheet, let own else { return sheet ?? own }

		return own.revision > sheet.revision ? own : sheet
	}

	/// The profile's iCloud Passwords, when installed.
	internal func iCloudPasswords(_ profileID: Profile.ID) -> BrowserExtension? {
		iCloudPasswordsInventory(profileID)?.extensions.first { $0.id == BrowserExtension.iCloudPasswordsID }
	}

	/// Whether Settings offers to get iCloud Passwords for the profile: only once it has read the
	/// profile's extensions and found it missing. A profile not read yet isn't "missing" (DEV-1489).
	internal func offersICloudPasswords(_ profileID: Profile.ID) -> Bool {
		hasICloudPasswords(profileID) == false
	}

	/// The profile an app-wide iCloud Passwords choice offers to install it in: the one Settings
	/// shows.
	internal var iCloudPasswordsProfile: Profile? {
		extensionProfiles.first { $0.id == selectedProfileID } ?? extensionProfiles.first
	}
}

/// Settings › General › Autofill's Passwords and Passkeys row (DEV-1487): opens the default for
/// profiles.
internal struct SettingsSignInRows: View {
	internal let store: StoreOf<SettingsFeature>

	internal var body: some View {
		SettingsDrillDownRow(
			String.localized(.appUI.settings.section.signIn),
			symbol: SettingsPage.signInSources.symbol,
			summary: String.localized(.appUI.settings.signInSources.defaultSummary)
		) {
			store.send(.ui(.pagePresented(.signInSources)))
		}
	}
}

/// A profile's Passwords and Passkeys row (DEV-1487), in Settings › Profiles: opens its sources.
internal struct SettingsProfileSignInSection: View {
	internal let store: StoreOf<SettingsFeature>
	internal let profile: Profile

	internal var body: some View {
		SettingsSection(
			String.localized(.appUI.settings.section.signIn),
			footer: String.localized(.appUI.settings.profileSignInFooter)
		) {
			SettingsDrillDownRow(
				String.localized(.appUI.settings.autofillSource.title),
				symbol: SettingsPage.profileSignIn.symbol,
				summary: store.generalPane.signIn.hasOwnSources(profile.id)
					? String.localized(.appUI.settings.signInSources.custom)
					: String.localized(.appUI.settings.signInSources.followsDefault)
			) {
				store.send(.ui(.pagePresented(.profileSignIn)))
			}
		}
	}
}

/// Offers Apple's iCloud Passwords to a profile that doesn't have it (DEV-1489). The store page opens in the profile, where Add to Chrome shows
/// Arx's install review.
internal struct SettingsICloudPasswordsRow: View {
	internal let store: StoreOf<SettingsFeature>
	internal let profile: Profile

	internal var body: some View {
		if store.state.offersICloudPasswords(profile.id) {
			SettingsRow(
				String.localized(.appUI.settings.iCloudPasswordsMissing),
				detail: String.localized(.appUI.settings.iCloudPasswordsMissingDetail(profile.name))
			) {
				Button(String.localized(.appUI.settings.getIcloudPasswords)) {
					store.send(.generalPane(.ui(.getICloudPasswords(profile.id))))
				}
			}
		}
	}
}

extension View {
	/// Reads whether the profile has iCloud Passwords while its sign-in choice is iCloud Passwords
	/// (`profileID`): when the row appears or the choice changes, and whenever a window comes to the
	/// front, as after installing it from the store in a browser window (DEV-1489).
	internal func readsICloudPasswords(
		store: StoreOf<SettingsFeature>,
		profileID: Profile.ID?
	) -> some View {
		task(id: profileID) {
			guard let profileID else { return }

			store.send(.ui(.iCloudPasswordsShown(profileID)))
		}
		.onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
			guard let profileID else { return }

			store.send(.ui(.iCloudPasswordsShown(profileID)))
		}
	}
}
