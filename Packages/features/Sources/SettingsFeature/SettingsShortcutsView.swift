import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Settings › Shortcuts' measures (DEV-1416): the list and the panel beside it share the pane's
/// content width.
internal enum SettingsShortcutsMetrics {
	internal static let panelWidth: CGFloat = 232

	/// Between the list and the panel.
	internal static let panelGap: CGFloat = 16
}

/// Every command with its hotkey, in two sections (DEV-1332): Customized Shortcuts, the commands
/// the person changed, shown only while there are any, then Default Shortcuts, the rest. A row
/// moves between them when its edit ends, never while its shortcut is being recorded.
///
/// A row is chosen with a click or with ↑ and ↓, and `SettingsShortcutPanel`, pinned beside the
/// list, edits it (DEV-1416). Return records the chosen row's shortcut and Escape lets it go. The
/// list leaves the panel's room on its trailing side.
internal struct SettingsShortcutsView: View {
	internal let store: StoreOf<SettingsShortcuts>
	internal let shortcuts: [SettingsShortcut]

	/// Where each row was when its recording started, so it stays there until the recording ends.
	@SwiftUI.State
	private var heldSections: [BrowserCommand: Bool] = [:]

	/// The list takes the arrows, Return and Escape while keys go to it.
	@FocusState
	private var isListFocused: Bool

	/// The pane's scroll view, which brings in a row the arrows moved to.
	@Environment(\.settingsPaneScrollProxy)
	private var scrollProxy: ScrollViewProxy?

	internal init(
		store: StoreOf<SettingsShortcuts>,
		shortcuts: [SettingsShortcut]
	) {
		self.store = store
		self.shortcuts = shortcuts
	}

	private var matches: [SettingsShortcut] {
		shortcuts.filter { shortcut in
			if shortcut.matches(store.shortcutQuery) { return true }
			guard
				let command = BrowserCommand(rawValue: shortcut.id),
				let alias = store.commandAliases.alias(for: command),
				let query = CommandAlias.normalized(store.shortcutQuery)
			else { return false }

			return alias.hasPrefix(query)
		}
	}

	internal static var searchIndex: [SettingsSearchEntry] {
		[
			.init(
				String.localized(.appUI.settingsSearch.commands),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.commands)),
				in: .shortcuts,
				destination: .row(.shortcuts, .commands)
			),
		]
	}

	/// Whether the row goes in Customized Shortcuts: where it was while it records, else whether the
	/// person changed anything of it.
	private func isCustomized(_ command: BrowserCommand) -> Bool {
		heldSections[command] ?? store.state.isCustomized(command)
	}

	/// Whether any command at all is customized, searched for or not.
	private var hasCustomizations: Bool {
		BrowserCommand.allCases.contains(where: isCustomized)
	}

	internal var body: some View {
		let matches = matches
		let customized = matches.filter { BrowserCommand(rawValue: $0.id).map(isCustomized) ?? false }
		let others = matches.filter { !(BrowserCommand(rawValue: $0.id).map(isCustomized) ?? false) }

		// The search is pinned in the pane's navigation bar.
		VStack(alignment: .leading, spacing: 12) {
			VStack(alignment: .leading, spacing: 20) {
				if hasCustomizations {
					SettingsSection(
						String.localized(.appUI.settings.shortcutsCustomized),
						caption: String.localized(.appUI.settings.shortcutsDescription)
					) {
						if customized.isEmpty {
							Text(localized: .appUI.settings.shortcutEmpty)
								.foregroundStyle(.secondary)
								.settingsRow()
						}
						rows(customized)
					}
				}
				SettingsSection(
					String.localized(.appUI.settings.shortcutsDefault),
					caption: hasCustomizations ? nil : String.localized(.appUI.settings.shortcutsDescription),
					content: {
						if others.isEmpty {
							Text(localized: .appUI.settings.shortcutEmpty)
								.foregroundStyle(.secondary)
								.settingsRow()
						}
						rows(others)
					},
					footer: { Text(localized: .appUI.settings.shortcutLocal) }
				)
			}
			.settingsAnchor(.commands)
			aiCommandsSection
			undoSection
			Button(String.localized(.appUI.settings.shortcutResetAll)) {
				store.send(.ui(.resetKeyboardShortcuts))
			}
			.padding(.horizontal, 14)
		}
		.padding(.trailing, SettingsShortcutsMetrics.panelWidth + SettingsShortcutsMetrics.panelGap)
		.contentShape(.rect)
		.focusable()
		.focusEffectDisabled()
		.focused($isListFocused)
		.onKeyPress(.upArrow) { moveSelection(by: -1, among: customized + others) }
		.onKeyPress(.downArrow) { moveSelection(by: 1, among: customized + others) }
		.onKeyPress(.return) {
			guard store.selectedCommand != nil else { return .ignored }

			store.send(.ui(.recordSelectedKeyboardShortcut))
			return .handled
		}
		.onKeyPress(.escape) {
			guard store.selectedCommand != nil else { return .ignored }

			store.send(.ui(.selectKeyboardCommand(nil)))
			return .handled
		}

		// A chosen row hands the keys to the list, and so does a recording that ended by a
		// shortcut or Escape; one that ended by a click in a field leaves them there.
		.onChange(of: store.selectedCommand) { _, command in
			if command != nil, store.recordingCommand == nil { isListFocused = true }
		}
		.onChange(of: store.listFocusRequests) { _, _ in isListFocused = true }
		.onChange(of: store.recordingCommand, initial: true) { _, command in holdSections(recording: command) }
		.onChange(of: store.shortcutConflict?.command) { _, _ in holdSections(recording: store.recordingCommand) }
		.onDisappear { store.send(.ui(.recordKeyboardShortcut(nil))) }
	}

	/// AI Commands (DEV-1518): Arx's and the person's, each with keys that run it on the page in
	/// front. They're no browser commands, so they have no menu items and no panel: the row's
	/// hotkey records, and a command's keys are never theirs.
	@ViewBuilder
	private var aiCommandsSection: some View {
		let rows: [SettingsAICommandShortcut] = store.state.aiCommandShortcutRows.filter { row in
			SettingsShortcut(id: row.command.id, title: row.title, keys: row.keys, searchTerms: row.searchTerms)
				.matches(store.shortcutQuery)
		}
		if !rows.isEmpty {
			SettingsSection(
				String.localized(.appUI.settings.aiCommandShortcuts),
				content: {
					ForEach(rows) { row in
						SettingsAICommandShortcutRow(store: store, row: row)
					}
				},
				footer: { Text(localized: .appUI.settings.aiCommandShortcutsDescription) }
			)
		}
	}

	/// Undo and Redo (DEV-1341): macOS's own keys, listed so ⌘Z can be found here, with who gets
	/// them, and why they can't be rebound.
	@ViewBuilder
	private var undoSection: some View {
		let shown = SettingsShortcut.undoAndRedo.filter { $0.matches(store.shortcutQuery) }
		if !shown.isEmpty {
			SettingsSection(
				String.localized(.appUI.settings.shortcutsUndo),
				content: {
					ForEach(shown) { shortcut in
						HStack(spacing: 10) {
							Image(systemName: shortcut.id == "undo" ? "arrow.uturn.backward" : "arrow.uturn.forward")
								.font(.system(size: 13))
								.foregroundStyle(.secondary)
								.frame(width: 20)
								.accessibilityHidden(true)
							Text(shortcut.title)
								.lineLimit(1)
							Spacer(minLength: 12)
							Text(shortcut.keys)
								.foregroundStyle(.secondary)
						}
						.padding(.vertical, 6)
						.frame(minHeight: 40)
						.accessibilityElement(children: .combine)
					}
				},
				footer: {
					Text(localized: .appUI.settings.shortcutsUndoDescription(BrowserCommand.undoOrganization.title))
				}
			)
		}
	}

	@ViewBuilder
	private func rows(_ shortcuts: [SettingsShortcut]) -> some View {
		ForEach(shortcuts) { shortcut in
			if let command = BrowserCommand(rawValue: shortcut.id) {
				SettingsShortcutRow(store: store, command: command, keys: shortcut.keys)
			}
		}
	}

	/// ↑ and ↓ walk the rows on screen, in their order.
	private func moveSelection(
		by offset: Int,
		among shortcuts: [SettingsShortcut]
	) -> KeyPress.Result {
		let commands = shortcuts.compactMap { BrowserCommand(rawValue: $0.id) }
		guard !commands.isEmpty else { return .ignored }

		store.send(.ui(.moveKeyboardSelection(by: offset, among: commands)))
		reveal(store.selectedCommand, movingDown: offset > 0)
		return .handled
	}

	/// Scrolls the row in whole, with its padding (DESIGN.md › Lists). A scroll view asked for a
	/// row only brings in the edge it reaches first, so going down it is asked for the row's end.
	private func reveal(
		_ command: BrowserCommand?,
		movingDown: Bool
	) {
		guard let command, let scrollProxy else { return }

		withAnimation(.smooth(duration: 0.2)) {
			scrollProxy.scrollTo(SettingsShortcutRowID(command, edge: movingDown ? .bottom : .top))
		}
	}

	/// Keeps a row whose shortcut is being recorded, or waits on a conflict, where it is.
	private func holdSections(recording command: BrowserCommand?) {
		let editing = Set([command, store.shortcutConflict?.command].compactMap(\.self))
		heldSections = heldSections.filter { editing.contains($0.key) }
		for command in editing where heldSections[command] == nil {
			heldSections[command] = store.state.isCustomized(command)
		}
	}
}

extension SettingsFeature.State {
	/// Whether the person changed anything of the command (DEV-1332): its shortcuts (recorded or
	/// removed), its alias, or its conflict resolution.
	internal func isCustomized(_ command: BrowserCommand) -> Bool {
		shortcuts.isCustomized(command)
	}
}

/// What an edge of a row of the list is called when Settings scrolls to it.
internal struct SettingsShortcutRowID: Hashable {
	internal enum Edge: Hashable {
		case top
		case bottom
	}

	internal let command: BrowserCommand
	internal let edge: Edge

	internal init(
		_ command: BrowserCommand,
		edge: Edge
	) {
		self.command = command
		self.edge = edge
	}
}

extension EnvironmentValues {
	/// The scroll view a Settings pane is in, for a pane that scrolls to its own rows.
	@Entry
	internal var settingsPaneScrollProxy: ScrollViewProxy? = nil
}

/// A command in the list (DEV-1416): its icon and name, its alias as a grey tag, and its hotkey.
/// A click chooses it for the panel; the hotkey starts recording.
private struct SettingsShortcutRow: View {
	internal let store: StoreOf<SettingsShortcuts>
	internal let command: BrowserCommand
	internal let keys: String

	internal init(
		store: StoreOf<SettingsShortcuts>,
		command: BrowserCommand,
		keys: String
	) {
		self.store = store
		self.command = command
		self.keys = keys
	}

	private var isRecording: Bool { store.recordingCommand == command }

	private var isSelected: Bool { store.selectedCommand == command }

	private var hasShortcut: Bool { store.keyboardShortcuts.shortcut(for: command) != nil }

	private var alias: String? { store.commandAliases.alias(for: command) }

	internal var body: some View {
		HStack(spacing: 10) {
			Image(systemName: command.symbol)
				.font(.system(size: 13))
				.foregroundStyle(.secondary)
				.frame(width: 20)
			Text(command.title)
				.lineLimit(1)
			Spacer(minLength: 0)
			if let alias {
				Text(alias)
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			hotkeyButton
		}
		.padding(.vertical, 6)
		.frame(minHeight: 40)
		.settingsGroupRowSelection(isSelected)
		.onTapGesture { store.send(.ui(.selectKeyboardCommand(command))) }
		.contextMenu {
			Button(String.localized(.appUI.settings.shortcutAdd)) {
				store.send(.ui(.addKeyboardShortcut(command)))
			}
			Button(String.localized(.appUI.settings.shortcutRemove)) {
				store.send(.ui(.assignKeyboardShortcut(command, nil)))
			}
			Button(String.localized(.appUI.settings.shortcutReset)) {
				store.send(.ui(.resetKeyboardShortcut(command)))
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(command.title))
		.accessibilityValue(Text(accessibilityValue))
		.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
		.accessibilityAction { store.send(.ui(.selectKeyboardCommand(command))) }
		.accessibilityAction(named: Text(localized: .appUI.settings.shortcutRecord)) {
			store.send(.ui(.recordKeyboardShortcut(command)))
		}
		.background {
			// Marks of the row's edges, for scrolling to it.
			VStack(spacing: 0) {
				Color.clear.frame(height: 0).id(SettingsShortcutRowID(command, edge: .top))
				Spacer(minLength: 0)
				Color.clear.frame(height: 0).id(SettingsShortcutRowID(command, edge: .bottom))
			}
			.accessibilityHidden(true)
		}
	}

	/// The keys, then the alias when there is one.
	private var accessibilityValue: String {
		let keys = hasShortcut ? keys : String.localized(.appUI.settings.shortcutNone)
		guard let alias else { return keys }

		return [keys, String.localized(.appUI.settings.shortcutRowAlias(alias))].formatted(.list(type: .and, width: .narrow))
	}

	private var hotkeyButton: some View {
		Button {
			store.send(.ui(.recordKeyboardShortcut(command)))
		} label: {
			Text(hasShortcut ? keys : String.localized(.appUI.settings.shortcutRecord))

				// Dimmed while there's no shortcut, so a recorded one stands out.
				.opacity(hasShortcut || isRecording ? 1 : 0.6)
				.frame(minWidth: 92)
		}

		// Recording reads as pressed, until a shortcut is pressed or the recording is cancelled.
		.buttonStyle(.arx(isRecording ? .primary : .secondary, size: .small))
	}
}

extension ShortcutConflictResolution {
	/// The picker's name for it (DEV-1332).
	internal var title: String {
		switch self {
		case .arx: String.localized(.appUI.settings.conflictArx)
		case .site: String.localized(.appUI.settings.conflictSite)
		case .both: String.localized(.appUI.settings.conflictBoth)
		case .delayed: String.localized(.appUI.settings.conflictDelayed)
		}
	}

	/// What it does, under the panel's picker (DEV-1332).
	internal var hint: String {
		switch self {
		case .arx: String.localized(.appUI.settings.conflictHintArx)
		case .site: String.localized(.appUI.settings.conflictHintSite)
		case .both: String.localized(.appUI.settings.conflictHintBoth)
		case .delayed: String.localized(.appUI.settings.conflictHintDelayed)
		}
	}
}

/// An AI command in Settings › Shortcuts (DEV-1518): its name and symbol, and its keys.
internal struct SettingsAICommandShortcut: Equatable, Identifiable {
	internal let command: AICommandReference
	internal let title: String
	internal let symbol: String
	internal let shortcut: BrowserCore.KeyboardShortcut?

	internal var id: String { command.id }

	internal var keys: String { shortcut?.display ?? "" }

	internal var searchTerms: String { shortcut?.searchTerms ?? "" }
}

extension SettingsShortcuts.State {
	/// Arx's AI commands, then the person's, with their keys.
	internal var aiCommandShortcutRows: [SettingsAICommandShortcut] {
		let commands = aiCommands
		return aiCommandReferences.compactMap { reference in
			switch reference {
			case let .builtIn(command):
				return .init(
					command: reference,
					title: command.title,
					symbol: command.symbol,
					shortcut: aiCommandShortcuts.shortcut(for: reference)
				)
			case let .custom(id):
				guard let command = commands.first(where: { $0.id == id }) else { return nil }
				return .init(
					command: reference,
					title: command.name,
					symbol: command.displaySymbol,
					shortcut: aiCommandShortcuts.shortcut(for: reference)
				)
			}
		}
	}
}

extension AICommandShortcutError {
	/// What the row says under it.
	internal var message: String {
		switch failure {
		case .invalid, .duplicate:
			String.localized(.appUI.settings.shortcutInvalid)
		case .reserved:
			String.localized(.appUI.settings.shortcutReserved)
		case let .takenByCommand(command?):
			String.localized(.appUI.settings.aiCommandShortcutTaken(command.title))
		case .takenByCommand(nil):
			String.localized(.appUI.settings.shortcutReserved)
		case .takenByAICommand:
			String.localized(.appUI.settings.aiCommandShortcutTakenByAnother)
		}
	}
}

/// An AI command's row: its hotkey records its keys, and its menu removes them.
private struct SettingsAICommandShortcutRow: View {
	internal let store: StoreOf<SettingsShortcuts>
	internal let row: SettingsAICommandShortcut

	private var isRecording: Bool { store.recordingAICommand == row.command }

	private var error: String? {
		guard let error = store.aiCommandShortcutError, error.command == row.command else { return nil }
		return error.message
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 10) {
				Image(systemName: row.symbol)
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.frame(width: 20)
				Text(row.title)
					.lineLimit(1)
				Spacer(minLength: 0)
				hotkeyButton
			}
			if isRecording {
				Text(localized: .appUI.settings.shortcutRecording)
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
			}
			if let error {
				Text(error)
					.font(SettingsTypography.caption)
					.foregroundStyle(.red)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.padding(.vertical, 6)
		.frame(minHeight: 40)
		.contextMenu {
			Button(String.localized(.appUI.settings.shortcutRemove)) {
				store.send(.ui(.assignAICommandShortcut(row.command, nil)))
			}
			.disabled(row.shortcut == nil)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(row.title))
		.accessibilityValue(Text(row.shortcut == nil ? String.localized(.appUI.settings.shortcutNone) : row.keys))
		.accessibilityAddTraits(.isButton)
		.accessibilityAction { store.send(.ui(.recordAICommandShortcut(row.command))) }
		.accessibilityAction(named: Text(localized: .appUI.settings.shortcutRemove)) {
			store.send(.ui(.assignAICommandShortcut(row.command, nil)))
		}
	}

	private var hotkeyButton: some View {
		Button {
			store.send(.ui(.recordAICommandShortcut(isRecording ? nil : row.command)))
		} label: {
			Text(row.shortcut == nil ? String.localized(.appUI.settings.shortcutRecord) : row.keys)
				.opacity(row.shortcut != nil || isRecording ? 1 : 0.6)
				.frame(minWidth: 92)
		}
		.buttonStyle(.arx(isRecording ? .primary : .secondary, size: .small))
		.overlay {
			// Only while recording: the browser's own shortcuts are held back just then.
			if isRecording {
				ShortcutRecorder(
					record: { shortcut in
						if let shortcut {
							store.send(.ui(.assignAICommandShortcut(row.command, shortcut)))
						} else {
							store.send(.ui(.recordAICommandShortcut(nil)))
						}
					},
					lostFocus: { store.send(.ui(.aiCommandRecordingLostFocus(row.command))) }
				)
				.allowsHitTesting(false)
			}
		}
	}
}
