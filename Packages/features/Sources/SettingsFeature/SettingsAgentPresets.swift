import AppUI
import BrowserCore
import SwiftUI

/// What a profile's settings need to show and change its agent permission preset (DEV-1421).
/// The app keeps the presets with its other agent settings and passes them in; without them
/// the section isn't shown.
public struct SettingsAgentPresets {
	/// The preset for all profiles.
	public var allProfiles: AutomationPreset

	/// The profiles that have a preset of their own.
	public var overrides: [Profile.ID: AutomationPreset]

	/// Sets a profile's own preset, or clears it with nil.
	public var setOverride: @MainActor (Profile.ID, AutomationPreset?) -> Void

	public init(
		allProfiles: AutomationPreset,
		overrides: [Profile.ID: AutomationPreset],
		setOverride: @escaping @MainActor (Profile.ID, AutomationPreset?) -> Void
	) {
		self.allProfiles = allProfiles
		self.overrides = overrides
		self.setOverride = setOverride
	}

	public init(
		_ preferences: AutomationPreferences,
		setOverride: @escaping @MainActor (Profile.ID, AutomationPreset?) -> Void
	) {
		self.init(
			allProfiles: preferences.preset,
			overrides: Dictionary(
				preferences.profilePresets.map { ($0.profileID, $0.preset) },
				uniquingKeysWith: { first, _ in first }
			),
			setOverride: setOverride
		)
	}
}

extension EnvironmentValues {
	/// The agent permission presets a profile's settings show, set by the app around Settings.
	@Entry
	public var settingsAgentPresets: SettingsAgentPresets?
}

/// Profiles › a profile › Agents: the profile's own preset, or the one for all profiles.
///
/// The person's own security decision: `SettingsPage.profile` is a `user` row, and no
/// `browser_settings` section or preference key reaches it.
internal struct SettingsProfileAgentsSection: View {
	private let profile: Profile

	@Environment(\.settingsAgentPresets)
	private var presets

	internal init(profile: Profile) {
		self.profile = profile
	}

	internal var body: some View {
		if let presets {
			let override: AutomationPreset? = presets.overrides[profile.id]
			SettingsSection(
				String.localized(.appUI.automation.preset.profileSection),
				footer: String.localized(.appUI.automation.preset.profileFooter)
			) {
				SettingsRow(
					String.localized(.appUI.automation.preset.profileRow),
					detail: (override ?? presets.allProfiles).detail
				) {
					AutomationProfilePresetPicker(
						String.localized(.appUI.automation.preset.profileRow),
						selection: Binding(
							get: { override },
							set: { presets.setOverride(profile.id, $0) }
						),
						inherited: presets.allProfiles
					)
					.labelsHidden()
					.fixedSize()
				}
			}
		}
	}
}
