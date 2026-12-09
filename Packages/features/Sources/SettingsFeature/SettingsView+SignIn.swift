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

/// Settings › General › Autofill's Autofill and Passkeys choices (DEV-1492), app-wide.
internal struct SettingsSignInRows: View {
	internal let store: StoreOf<SettingsFeature>

	internal var body: some View {
		SettingsRow(
			String.localized(.appUI.settings.autofillSource.title),
			detail: String.localized(.appUI.settings.autofillSource.explanation)
		) {
			Picker(
				String.localized(.appUI.settings.autofillSource.title),
				selection: Binding(
					get: { store.generalPane.autofillSource },
					set: { store.send(.generalPane(.ui(.autofillSource($0)))) }
				)
			) {
				ForEach(AutofillSource.allCases, id: \.self) { source in
					Text(source.title).tag(source)
				}
			}
			.labelsHidden()
			.fixedSize()
		}
		.settingsAnchor(.autofillSource)
		.readsICloudPasswords(
			store: store,
			profileID: store.generalPane.autofillSource == .iCloudPasswords ? store.iCloudPasswordsProfile?.id : nil
		)
		if store.generalPane.autofillSource == .iCloudPasswords, let profile = store.iCloudPasswordsProfile {
			SettingsICloudPasswordsRow(store: store, profile: profile)
		}
		SettingsRow(
			String.localized(.appUI.settings.passkeySource.title),
			detail: String.localized(.appUI.settings.passkeySource.explanation)
		) {
			Picker(
				String.localized(.appUI.settings.passkeySource.title),
				selection: Binding(
					get: { store.generalPane.passkeySource },
					set: { store.send(.generalPane(.ui(.passkeySource($0)))) }
				)
			) {
				ForEach(PasskeySource.allCases, id: \.self) { source in
					Text(source.title).tag(source)
				}
			}
			.labelsHidden()
			.fixedSize()
		}
		.settingsAnchor(.passkeySource)
	}
}

/// A profile's own Autofill and Passkeys choices (DEV-1492), in Settings › Profiles.
internal struct SettingsProfileSignInSection: View {
	internal let store: StoreOf<SettingsFeature>
	internal let profile: Profile

	internal var body: some View {
		let overrides = store.generalPane.signInOverrides[profile.id]
		SettingsSection(
			String.localized(.appUI.settings.section.signIn),
			footer: String.localized(.appUI.settings.profileSignInFooter)
		) {
			SettingsRow(String.localized(.appUI.settings.autofillSource.title)) {
				Picker(
					String.localized(.appUI.settings.autofillSource.title),
					selection: Binding(
						get: { overrides.autofill },
						set: { store.send(.generalPane(.ui(.profileAutofillSource(profile.id, $0)))) }
					)
				) {
					Text(String.localized(.appUI.siteMenu.defaultSetting(store.generalPane.autofillSource.title)))
						.tag(AutofillSource?.none)
					Divider()
					ForEach(AutofillSource.allCases, id: \.self) { source in
						Text(source.title).tag(Optional(source))
					}
				}
				.labelsHidden()
				.fixedSize()
			}
			.readsICloudPasswords(
				store: store,
				profileID: store.generalPane.signIn.autofill(for: profile.id) == .iCloudPasswords ? profile.id : nil
			)
			if store.generalPane.signIn.autofill(for: profile.id) == .iCloudPasswords {
				SettingsICloudPasswordsRow(store: store, profile: profile)
			}
			SettingsRow(String.localized(.appUI.settings.passkeySource.title)) {
				Picker(
					String.localized(.appUI.settings.passkeySource.title),
					selection: Binding(
						get: { overrides.passkeys },
						set: { store.send(.generalPane(.ui(.profilePasskeySource(profile.id, $0)))) }
					)
				) {
					Text(String.localized(.appUI.siteMenu.defaultSetting(store.generalPane.passkeySource.title)))
						.tag(PasskeySource?.none)
					Divider()
					ForEach(PasskeySource.allCases, id: \.self) { source in
						Text(source.title).tag(Optional(source))
					}
				}
				.labelsHidden()
				.fixedSize()
			}
		}
	}
}

/// With iCloud Passwords chosen, Arx leaves sign-in fields to Apple's extension: this offers it to
/// a profile that doesn't have it. The store page opens in the profile, where Add to Chrome shows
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
