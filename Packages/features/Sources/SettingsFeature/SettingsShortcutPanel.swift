import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// The panel beside Settings › Shortcuts' list (DEV-1416): one grouped card, pinned while the list
/// scrolls, as tall as what it holds. It edits the chosen command; with none chosen it explains
/// the four Conflict resolution choices.
internal struct SettingsShortcutPanel: View {
	internal let store: StoreOf<SettingsShortcuts>

	/// What registering the global Little Arx shortcut last reported, as Settings › Links shows.
	internal let globalShortcutMessage: String?

	internal init(
		store: StoreOf<SettingsShortcuts>,
		globalShortcutMessage: String?
	) {
		self.store = store
		self.globalShortcutMessage = globalShortcutMessage
	}

	internal var body: some View {
		// Scrolls only where the window is too short for a long panel, such as with larger text.
		ViewThatFits(in: .vertical) {
			card
			ScrollView { card }
				.scrollIndicators(.hidden)
		}
		.frame(width: SettingsShortcutsMetrics.panelWidth)
	}

	private var card: some View {
		SettingsGroupCard {
			VStack(alignment: .leading, spacing: 12) {
				if let command = store.selectedCommand {
					SettingsShortcutCommandPanel(
						store: store,
						command: command,
						globalShortcutMessage: globalShortcutMessage
					)
					.id(command)
				} else {
					SettingsShortcutGuide()
				}
			}
			.padding(.vertical, 14)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}

/// The panel's text styles.
private enum SettingsShortcutPanelTypography {
	internal static let title: Font = .system(size: 13, weight: .bold)
	internal static let term: Font = .system(size: 11, weight: .semibold)
}

/// Nothing chosen: what the panel is for, and who gets a command's keys under each choice.
private struct SettingsShortcutGuide: View {
	internal var body: some View {
		ArxKeyCap("⌘")
		VStack(alignment: .leading, spacing: 2) {
			Text(localized: .appUI.settings.shortcutPanelSelect)
				.font(SettingsShortcutPanelTypography.title)
				.accessibilityAddTraits(.isHeader)
			Text(localized: .appUI.settings.shortcutPanelSelectDetail)
				.font(SettingsTypography.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
		Divider()
		VStack(alignment: .leading, spacing: 8) {
			Text(localized: .appUI.settings.conflictResolution)
				.font(SettingsShortcutPanelTypography.title)
				.accessibilityAddTraits(.isHeader)
			ForEach(ShortcutConflictResolution.allCases, id: \.self) { resolution in
				VStack(alignment: .leading, spacing: 1) {
					Text(resolution.title)
						.font(SettingsShortcutPanelTypography.term)
					Text(resolution.hint)
						.font(SettingsTypography.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				.accessibilityElement(children: .combine)
			}
			Text(localized: .appUI.settings.conflictResolutionNote)
				.font(SettingsTypography.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}

/// The chosen command: its keys as key caps, which record on a click, its name, its Conflict
/// resolution, its alias, its own option and Reset.
private struct SettingsShortcutCommandPanel: View {
	internal let store: StoreOf<SettingsShortcuts>
	internal let command: BrowserCommand
	internal let globalShortcutMessage: String?

	@SwiftUI.State
	private var aliasDraft: String

	/// The Alias field is being edited: what's typed stays, whatever the saved alias does.
	@SwiftUI.State
	private var isAliasFocused: Bool = false

	internal init(
		store: StoreOf<SettingsShortcuts>,
		command: BrowserCommand,
		globalShortcutMessage: String?
	) {
		self.store = store
		self.command = command
		self.globalShortcutMessage = globalShortcutMessage
		self._aliasDraft = .init(initialValue: store.commandAliases.alias(for: command) ?? "")
	}

	private var shortcuts: [BrowserCore.KeyboardShortcut] {
		store.keyboardShortcuts.shortcuts(for: command)
	}

	private var isRecording: Bool { store.recordingCommand == command }

	internal var body: some View {
		keys
		VStack(alignment: .leading, spacing: 2) {
			Text(command.title)
				.font(SettingsShortcutPanelTypography.title)
				.accessibilityAddTraits(.isHeader)

			// Only where the command bar has a second line for the command.
			if !command.subtitle.isEmpty {
				Text(command.subtitle)
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}

		// No shortcut, nothing to resolve. With one, the alias follows the conflict's choice with no
		// line between them (29 Nov 2026): both are about how the command is reached.
		if !shortcuts.isEmpty {
			Divider()
			conflictResolution
		} else {
			Divider()
		}
		alias
		if command == .littleArx {
			Divider()
			globalShortcut
		}
		Divider()
		actions
	}

	// MARK: - Keys

	@ViewBuilder
	private var keys: some View {
		if isRecording {
			recorder
		} else if shortcuts.isEmpty {
			// No keys yet: two empty caps where they would be, which record like filled ones.
			Button {
				store.send(.ui(.recordKeyboardShortcut(command)))
			} label: {
				caps(["", ""], isDimmed: true)
			}
			.buttonStyle(.plain)
			.accessibilityLabel(Text(localized: .appUI.settings.shortcutRecord))
			.accessibilityValue(Text(localized: .appUI.settings.shortcutNone))
		} else {
			// Every shortcut the command has, the menu's first (DEV-920).
			VStack(alignment: .leading, spacing: ArxKeyCap.spacing) {
				ForEach(shortcuts, id: \.self) { shortcut in
					Button {
						store.send(.ui(.recordKeyboardShortcut(command)))
					} label: {
						caps(shortcut.keyCaps)
					}
					.buttonStyle(.plain)
					.accessibilityLabel(Text(command.title))
					.accessibilityValue(Text(shortcut.display))
					.accessibilityHint(Text(localized: .appUI.settings.shortcutRecord))
				}
			}
		}
		if let error = store.shortcutError {
			Text(error)
				.font(SettingsTypography.caption)
				.foregroundStyle(.red)
				.fixedSize(horizontal: false, vertical: true)
		}
		if let pending = store.shortcutConflict, pending.command == command, let shortcut = pending.shortcut {
			assignedElsewhere(shortcut)
		}
	}

	private func caps(
		_ labels: [String],
		isDimmed: Bool = false
	) -> some View {
		HStack(spacing: ArxKeyCap.spacing) {
			ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
				ArxKeyCap(label, isDimmed: isDimmed)
			}
		}
	}

	/// Recording: the modifiers as dimmed caps, waiting for the keys.
	private var recorder: some View {
		VStack(alignment: .leading, spacing: 8) {
			caps(["⌘", "⌥", "⇧", "⌃"], isDimmed: true)
				.overlay {
					// Only while recording: the browser's own shortcuts are held back just then.
					ShortcutRecorder(
						record: { shortcut in
							if let shortcut {
								store.send(.ui(.assignKeyboardShortcut(command, shortcut)))
							} else {
								store.send(.ui(.recordKeyboardShortcut(nil)))
							}
						},
						lostFocus: { store.send(.ui(.keyboardRecordingLostFocus(command))) }
					)
				}
			Text(localized: .appUI.settings.shortcutRecording)
				.font(SettingsTypography.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	/// The shortcut just pressed, or one of the defaults Reset restores, belongs to another
	/// command: replace it there, or keep things as they are.
	private func assignedElsewhere(_ shortcut: BrowserCore.KeyboardShortcut) -> some View {
		let owners = store.keyboardShortcuts
			.conflicts(for: shortcut, excluding: command)
			.map(\.title)
			.formatted(.list(type: .and))
		return VStack(alignment: .leading, spacing: 6) {
			Text(String.localized(.appUI.settings.shortcutConflict) + " " + owners)
				.font(SettingsTypography.caption)
				.fixedSize(horizontal: false, vertical: true)
			ArxFlowLayout(spacing: 6) {
				Button(String.localized(.appUI.common.cancel)) {
					store.send(.ui(.cancelKeyboardConflict))
				}
				.buttonStyle(.arx(.secondary, size: .small))
				Button(String.localized(.appUI.settings.shortcutReplace)) {
					store.send(.ui(.replaceKeyboardShortcut))
				}
				.buttonStyle(.arx(.primary, size: .small))
			}
		}
	}

	// MARK: - Conflict resolution

	/// Arx, Site, Both or Delayed (DEV-1332), with what the chosen one does under it. Dimmed at
	/// Arx for the commands that always keep their keys, and while the command has no ⌘ shortcut,
	/// which a page can't be asked about first.
	private var conflictResolution: some View {
		let offers = command.offersConflictResolution(
			shortcuts: shortcuts,
			followsAllKeys: store.followsAllShortcutKeys
		)
		let resolution = offers ? store.shortcutConflictChoices.resolution(for: command) : .arx
		return VStack(alignment: .leading, spacing: 6) {
			Text(localized: .appUI.settings.conflictResolution)
				.accessibilityHidden(true)
			ArxDropdown(
				String.localized(.appUI.settings.conflictResolution),
				selection: Binding(
					get: { resolution },
					set: { store.send(.ui(.shortcutConflictResolutionChanged(command, $0))) }
				),
				options: ShortcutConflictResolution.allCases.map { .init(id: $0, title: $0.title) },
				size: .regular,
				fillsWidth: true
			)
			.disabled(!offers)
			Text(conflictHint(resolution, offers: offers))
				.font(SettingsTypography.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func conflictHint(
		_ resolution: ShortcutConflictResolution,
		offers: Bool
	) -> String {
		if BrowserCommand.keepsItsKeys.contains(command) {
			return String.localized(.appUI.settings.conflictKept)
		}
		guard offers else { return String.localized(.appUI.settings.conflictNeedsCommand) }

		return resolution.hint
	}

	// MARK: - Alias

	/// Saved on Return or when the field loses focus.
	private var alias: some View {
		VStack(alignment: .leading, spacing: 6) {
			// The field Settings › Links' app link editor uses, with its name inside it.
			SettingsTextField(
				String.localized(.appUI.settings.alias),
				text: $aliasDraft,
				onEditingChanged: { focused in
					isAliasFocused = focused
					if !focused { commitAlias() }
				},
				onSubmit: commitAlias
			)
			.onChange(of: store.commandAliases.alias(for: command)) { _, alias in
				if !isAliasFocused { aliasDraft = alias ?? "" }
			}
			if let error = store.aliasError, error.command == command {
				Text(error.message)
					.font(SettingsTypography.caption)
					.foregroundStyle(.red)
					.fixedSize(horizontal: false, vertical: true)
			}
			Text(localized: .appUI.settings.aliasCommandHelp)
				.font(SettingsTypography.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func commitAlias() {
		guard aliasDraft != (store.commandAliases.alias(for: command) ?? "") else { return }

		store.send(.ui(.commandAliasChanged(command, aliasDraft)))
	}

	// MARK: - The command's own option

	/// New Little Arx window also works from other apps: the same setting as Settings › Links'.
	private var globalShortcut: some View {
		HStack(alignment: .center, spacing: 10) {
			VStack(alignment: .leading, spacing: 2) {
				Text(localized: .appUI.settings.globalShortcut)
					.fixedSize(horizontal: false, vertical: true)
				Text(globalShortcutMessage ?? String.localized(.appUI.settings.globalShortcutExplanation))
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 0)
			Toggle(
				String.localized(.appUI.settings.globalShortcut),
				isOn: Binding(
					get: { store.linkClicks.globalLittleArxEnabled },
					set: { store.send(.ui(.globalLittleArxEnabled($0))) }
				)
			)
			.toggleStyle(.switch)
			.controlSize(.small)
			.labelsHidden()
		}
		.accessibilityElement(children: .combine)
	}

	// MARK: - Actions

	/// Reset, dimmed while the command has its default shortcuts, and the rest under "…".
	private var actions: some View {
		ViewThatFits(in: .horizontal) {
			HStack(spacing: 6) {
				reset(String.localized(.appUI.settings.shortcutResetOne))
				more
			}

			// A longer language keeps the pair on one line with the shorter name.
			HStack(spacing: 6) {
				reset(String.localized(.appUI.settings.shortcutReset))
				more
			}
			VStack(alignment: .leading, spacing: 6) {
				reset(String.localized(.appUI.settings.shortcutReset))
				more
			}
		}
	}

	private func reset(_ title: String) -> some View {
		Button(title) {
			store.send(.ui(.resetKeyboardShortcut(command)))
		}
		.buttonStyle(.arx(.secondary, size: .small))
		.disabled(!store.keyboardShortcuts.contains { $0.command == command })
		.accessibilityLabel(Text(localized: .appUI.settings.shortcutResetOne))
	}

	/// What the row's context menu also offers: another shortcut beside these, as Next Tab's ⌘⇧]
	/// and ⌃Tab (DEV-920), and removing them.
	private var more: some View {
		Menu {
			Button(String.localized(.appUI.settings.shortcutAdd)) {
				store.send(.ui(.addKeyboardShortcut(command)))
			}
			Button(String.localized(.appUI.settings.shortcutRemove)) {
				store.send(.ui(.assignKeyboardShortcut(command, nil)))
			}
			.disabled(shortcuts.isEmpty)
		} label: {
			Text(verbatim: "…")
		}
		.menuStyle(.button)
		.menuIndicator(.hidden)
		.buttonStyle(.arx(.secondary, size: .small))
		.arxMenuHover()
		.fixedSize()
		.accessibilityLabel(Text(localized: .appUI.settings.shortcutMore))
	}
}
