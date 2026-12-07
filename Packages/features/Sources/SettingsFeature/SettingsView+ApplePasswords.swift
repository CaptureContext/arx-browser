import AppUI
import BrowserCore
import SwiftUI

extension SettingsView {
	/// General › Autofill: the one profile whose autofill also offers logins from Apple Passwords
	/// (DEV-1487, an experiment on its own branch). Off by default. One Apple Passwords store fits one
	/// profile, so this names a profile instead of turning it on per profile.
	internal var applePasswordsRow: some View {
		SettingsRow(
			String.localized(.appUI.settings.applePasswords),
			detail: String.localized(.appUI.settings.applePasswordsExplanation)
		) {
			Picker(
				String.localized(.appUI.settings.applePasswords),
				selection: Binding(
					get: { store.general.applePasswordsProfileID },
					set: { store.send(.generalPane(.ui(.applePasswordsProfile($0)))) }
				)
			) {
				Text(localized: .appUI.settings.applePasswordsOff).tag(Profile.ID?.none)
				ForEach(store.extensionProfiles) { profile in
					Text(verbatim: profile.name).tag(Optional(profile.id))
				}
			}
			.labelsHidden()
			.fixedSize()
		}
		.settingsAnchor(.applePasswords)
	}
}
