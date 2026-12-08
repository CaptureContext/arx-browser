import AppUI
import BrowserCore
import BrowserEngineClient
import SwiftUI
import _ComposableArchitecture

extension SettingsFeature.State {
	/// Whether the profile has Apple's iCloud Passwords, when Settings has read its extensions; nil
	/// when it hasn't.
	internal func hasICloudPasswords(_ profileID: Profile.ID) -> Bool? {
		guard let inventory = extensions.inventory, inventory.profileID == profileID else { return nil }

		return inventory.extensions.contains { $0.id == BrowserExtension.iCloudPasswordsID }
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
		if store.state.hasICloudPasswords(profile.id) != true {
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
