import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Local assistants › Permission presets (DEV-1421): the preset for all profiles, and a button
/// that puts every client on the presets. Each profile's own preset is in its settings.
///
/// The person's own security decision: the sheet is the `automation` destination, a `user` row
/// in `SettingsRowIndex.swift`, and `browser_settings` has no key or section for it.
internal struct AutomationPresetsSection: View {
	internal let store: StoreOf<AppFeature>

	internal init(store: StoreOf<AppFeature>) {
		self.store = store
	}

	internal var body: some View {
		let preset: AutomationPreset = store.automationPreferences.preset
		SettingsSection(
			String.localized(.appUI.automation.preset.title),
			footer: String.localized(.appUI.automation.preset.footer)
		) {
			SettingsRow(String.localized(.appUI.automation.preset.allProfiles), detail: preset.detail) {
				AutomationPresetPicker(
					String.localized(.appUI.automation.preset.allProfiles),
					selection: Binding(
						get: { preset },
						set: { store.send(.automation(.ui(.preset($0)))) }
					)
				)
				.labelsHidden()
				.fixedSize()
				.accessibilityIdentifier("automation-preset-all-profiles")
			}
			if !handMadeClients.isEmpty {
				// The button names the action; the row says what it costs.
				SettingsRow(String.localized(.appUI.automation.preset.useForAllDetail)) {
					Button(String.localized(.appUI.automation.preset.useForAll)) {
						store.send(.automation(.ui(.followPresets)))
					}
					.labelStyle(.titleOnly)
					.accessibilityIdentifier("automation-preset-use-for-all")
				}
			}
		}
	}

	/// The outside agents whose access was set by hand. The built-in assistant's clients keep
	/// their own fixed grant and aren't counted.
	private var handMadeClients: [AutomationClient] {
		let assistants = Set(store.automationPreferences.assistantClients.map(\.clientID))
		return store.automationPreferences.clients.filter { !$0.followsPresets && !assistants.contains($0.id) }
	}
}

/// What a client's preset menu shows and sets.
internal enum AutomationClientPresetChoice: Hashable, Sendable {
	/// The presets in Settings, for the profiles the client reaches.
	case fromSettings

	/// A hand-made grant that equals this preset; choosing it applies the preset once.
	case preset(AutomationPreset)

	/// A hand-made grant that equals no preset.
	case custom

	/// What the client holds now.
	internal init(
		_ client: AutomationClient,
		developerMode: Bool
	) {
		if client.followsPresets {
			self = .fromSettings
		} else if let preset = client.matchingPreset(developerMode: developerMode) {
			self = .preset(preset)
		} else {
			self = .custom
		}
	}
}

/// A client's preset: From Settings, one of the five applied once, or Custom while its access
/// equals none of them.
internal struct AutomationClientPresetRow: View {
	private let store: StoreOf<AppFeature>
	private let client: AutomationClient

	internal init(
		store: StoreOf<AppFeature>,
		client: AutomationClient
	) {
		self.store = store
		self.client = client
	}

	internal var body: some View {
		let choice = AutomationClientPresetChoice(client, developerMode: store.settings.general.developerModeEnabled)
		HStack(spacing: 10) {
			Image(systemName: "slider.horizontal.3")
				.font(.system(size: 13))
				.foregroundStyle(.secondary)
				.frame(width: 20)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(localized: .appUI.automation.preset.clientRow)
				// The preset From Settings gives now, named above what it allows.
				if choice == .fromSettings, let preset = store.automationPreferences.preset(following: client.scopes) {
					Text(preset.title)
						.font(.caption.weight(.semibold))
						.foregroundStyle(.secondary)
				}
				Text(detail(choice))
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 12)
			Picker(
				String.localized(.appUI.automation.preset.clientRow),
				selection: Binding(
					get: { choice },
					set: { choose($0) }
				)
			) {
				Text(localized: .appUI.automation.preset.name.fromSettings)
					.tag(AutomationClientPresetChoice.fromSettings)
				Divider()
				ForEach(AutomationPreset.allCases, id: \.self) { preset in
					Text(preset.title).tag(AutomationClientPresetChoice.preset(preset))
				}

				// Listed only while it's what the client holds: switches below make a grant custom.
				if choice == .custom {
					Divider()
					Text(localized: .appUI.automation.preset.name.custom)
						.tag(AutomationClientPresetChoice.custom)
				}
			}
			.labelsHidden()
			.fixedSize()
			.accessibilityIdentifier("automation-preset-\(client.id)")
		}
		.padding(.vertical, 10)
	}

	private func detail(_ choice: AutomationClientPresetChoice) -> String {
		switch choice {
		case .fromSettings:
			guard let preset = store.automationPreferences.preset(following: client.scopes)
			else { return String.localized(.appUI.automation.preset.detail.noScope) }
			return preset.detail

		case let .preset(preset):
			return preset.detail

		case .custom:
			return String.localized(.appUI.automation.preset.detail.custom)
		}
	}

	private func choose(_ choice: AutomationClientPresetChoice) {
		switch choice {
		case .fromSettings: store.send(.automation(.ui(.clientPreset(client.id, nil))))
		case let .preset(preset): store.send(.automation(.ui(.clientPreset(client.id, preset))))
		case .custom: break
		}
	}
}
