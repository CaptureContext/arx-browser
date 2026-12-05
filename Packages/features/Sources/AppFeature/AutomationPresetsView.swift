import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Settings › MCP › Permission presets (DEV-1421): the preset for all profiles, and a button
/// that puts every client on the presets. Each profile's own preset is in its settings.
///
/// The person's own security decision: `agentPresets` is a `user` row in `SettingsRowIndex.swift`,
/// and `browser_settings` has no key or section for it.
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

/// All profiles (DEV-1428): one switch that gives a client every profile, ones created later
/// included, so trusting an agent fully is this and a wide preset together. Nothing reaches a
/// profile without it or the profile's own switch; private windows are never part of it.
internal struct AutomationClientAllProfilesRow: View {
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
		HStack(spacing: 10) {
			Image(systemName: "person.2")
				.font(.system(size: 13))
				.foregroundStyle(.secondary)
				.frame(width: 20)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(localized: .appUI.automation.allProfilesScope)
				Text(localized: .appUI.automation.allProfilesScopeDetail)
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 12)
			Toggle(
				String.localized(.appUI.automation.allProfilesScope),
				isOn: Binding(
					get: { client.reachesAllProfiles },
					set: { store.send(.automation(.ui(.clientAllProfiles(client.id, $0)))) }
				)
			)
			.toggleStyle(.switch)
			.controlSize(.small)
			.labelsHidden()
			.accessibilityIdentifier("automation-all-profiles-\(client.id)")
		}
		.padding(.vertical, 10)
		.accessibilityElement(children: .combine)
	}
}

/// Background tabs only (DEV-868): the client works only in its own background spaces, pages
/// with no window, and sees none of the person's spaces, folders, tabs or windows.
internal struct AutomationClientBackgroundOnlyRow: View {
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
		HStack(spacing: 10) {
			Image(systemName: "square.stack.3d.down.right")
				.font(.system(size: 13))
				.foregroundStyle(.secondary)
				.frame(width: 20)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(localized: .appUI.automation.backgroundOnly)
				Text(localized: .appUI.automation.backgroundOnlyNote)
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 12)
			Toggle(
				String.localized(.appUI.automation.backgroundOnly),
				isOn: Binding(
					get: { client.backgroundOnly },
					set: { store.send(.automation(.ui(.clientBackgroundOnly(client.id, $0)))) }
				)
			)
			.toggleStyle(.switch)
			.controlSize(.small)
			.labelsHidden()
			.accessibilityIdentifier("automation-background-only-\(client.id)")
		}
		.padding(.vertical, 10)
		.accessibilityElement(children: .combine)
	}
}

/// A client's preset: From Settings, one of the five applied once, or Custom while its access
/// equals none of them. Under it, what the client gets in each profile it reaches: the
/// profile's preset for one that follows them, and each profile whose preset allows less than
/// a grant set by hand.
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
				ForEach(details(choice), id: \.self) { line in
					Text(line)
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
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

	/// The lines under the row's title.
	private func details(_ choice: AutomationClientPresetChoice) -> [String] {
		let reached: [Profile] = store.workspace.profiles.filter { profile in
			client.scopes.contains { $0.profileID == profile.id }
		}
		switch choice {
		case .fromSettings:
			guard !reached.isEmpty else { return [String.localized(.appUI.automation.preset.detail.noScope)] }

			// One preset everywhere: say what it allows. Several: name each profile's.
			let presets = reached.map { store.automationPreferences.preset(for: $0.id) }
			if let preset = presets.first, Set(presets).count == 1 { return [preset.title, preset.detail] }
			return zip(presets, reached).map { preset, profile in
				String.localized(.appUI.automation.preset.detail.inProfile(preset.title, profile.name))
			}

		case let .preset(preset):
			return [preset.detail] + capped(reached)

		case .custom:
			return [String.localized(.appUI.automation.preset.detail.custom)] + capped(reached)
		}
	}

	/// A line for each reached profile whose preset allows less than the client's own access.
	private func capped(_ reached: [Profile]) -> [String] {
		let capping = store.automationPreferences.cappingProfiles(
			of: client,
			among: reached.map(\.id),
			developerMode: store.settings.general.developerModeEnabled
		)
		return capping.compactMap { cap in
			reached.first { $0.id == cap.profileID }.map { profile in
				String.localized(.appUI.automation.preset.detail.cappedIn(cap.preset.title, profile.name))
			}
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
