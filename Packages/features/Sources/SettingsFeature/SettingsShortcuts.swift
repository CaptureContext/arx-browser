import AppUI
import BrowserCore
import _ComposableArchitecture

/// Settings › Shortcuts: the list's selection, which the panel beside it edits (DEV-1416): the
/// command's shortcuts, recorded in the panel, with conflicts and Reset, its alias, its Conflict
/// resolution (DEV-1332) and its own option; and the list's search.
@Reducer
public struct SettingsShortcuts {
	@ObservableState
	public struct State: Equatable {
		/// The command the panel shows, or nil while it explains the conflict choices (DEV-1416).
		public var selectedCommand: BrowserCommand?
		public var recordingCommand: BrowserCommand?

		/// The shortcut being recorded goes beside the command's others (DEV-920).
		public var recordingAddsShortcut: Bool

		/// Counts the recordings that ended with the keys going back to the list: by a shortcut,
		/// Escape or Reset, not by the keys going elsewhere, such as into the Alias field, which
		/// keeps them (DEV-1416). The list takes the keys when it changes.
		public var listFocusRequests: Int = 0

		/// The conflict on screen came from Reset to Default: Replace restores every default.
		public var shortcutConflictResets: Bool
		public var shortcutConflict: ShortcutBinding?
		public var shortcutError: String?

		/// Why the alias just typed for a command wasn't saved.
		public var aliasError: SettingsFeature.State.AliasError?

		/// The list's search, from the Settings window's search field.
		public var shortcutQuery: String

		/// Whether the engine reports every key combination Arx can bind (DEV-1332). Until it does, a
		/// shortcut without ⌘ can't reach a page first, and its picker stays at Arx.
		public var followsAllShortcutKeys: Bool = false

		/// Keyboard shortcut overrides. Validated before every write.
		@Shared
		public var keyboardShortcuts: [ShortcutBinding]

		/// Words that find commands in the command bar. Validated before every write.
		@Shared
		public var commandAliases: [CommandAlias]

		/// Conflict resolution per command (DEV-1332), where it differs from the default.
		@Shared
		public var shortcutConflictChoices: [ShortcutConflictOverride]

		/// New Little Arx window's own option, the global shortcut, which Settings › Links edits
		/// too (DEV-1416).
		@Shared
		public var linkClicks: LinkClickPreferences

		public init(query: String = "") {
			self.selectedCommand = nil
			self.recordingCommand = nil
			self.recordingAddsShortcut = false
			self.shortcutConflictResets = false
			self.shortcutConflict = nil
			self.shortcutError = nil
			self.aliasError = nil
			self.shortcutQuery = query
			self._keyboardShortcuts = Shared(.keyboardShortcuts)
			self._commandAliases = Shared(.commandAliases)
			self._shortcutConflictChoices = Shared(.shortcutConflictChoices)
			self._linkClicks = Shared(.linkClicks)
		}

		/// Whether the person changed anything of the command (DEV-1332): its shortcuts (recorded or
		/// removed), its alias, or its conflict resolution.
		internal func isCustomized(_ command: BrowserCommand) -> Bool {
			keyboardShortcuts.contains { $0.command == command }
			|| commandAliases.alias(for: command) != nil
			|| shortcutConflictChoices.contains { $0.command == command }
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(Observation)

		@CasePathable
		public enum UI: Sendable {
			case shortcutQueryChanged(String)

			/// A row was chosen, or nil for none: the panel shows it (DEV-1416).
			case selectKeyboardCommand(BrowserCommand?)

			/// ↑ or ↓ in the list: the selection moves by `offset` through `commands`, the rows in
			/// the order the list shows them. With nothing selected among them, ↓ takes the first
			/// row and ↑ the last.
			case moveKeyboardSelection(by: Int, among: [BrowserCommand])
			case recordKeyboardShortcut(BrowserCommand?)

			/// Return in the list: records the selected command's shortcut.
			case recordSelectedKeyboardShortcut

			/// The recorder stopped being where keys go, such as after a click in the alias field:
			/// recording ends, unless a conflict is waiting for its answer.
			case keyboardRecordingLostFocus(BrowserCommand)

			/// Add Shortcut: records another shortcut for the command (DEV-920).
			case addKeyboardShortcut(BrowserCommand)
			case assignKeyboardShortcut(BrowserCommand, BrowserCore.KeyboardShortcut?)
			case replaceKeyboardShortcut
			case cancelKeyboardConflict
			case resetKeyboardShortcut(BrowserCommand)
			case resetKeyboardShortcuts

			/// The alias field of a command was committed; empty removes the alias.
			case commandAliasChanged(BrowserCommand, String)

			/// A command's Conflict resolution picker (DEV-1332): who gets its keys when the page
			/// would handle them too.
			case shortcutConflictResolutionChanged(BrowserCommand, ShortcutConflictResolution)

			/// New Little Arx window's own option in the panel (DEV-1416): the same setting as
			/// Settings › Links' "Enable global Little Arx shortcut".
			case globalLittleArxEnabled(Bool)
		}

		@CasePathable
		public enum Event: Sendable {
			/// The engine reports every key combination Arx can bind, not only ⌘ ones (DEV-1332).
			case followsAllShortcutKeys(Bool)
		}

		@CasePathable
		public enum Delegate: Sendable {}

		@CasePathable
		public enum Observation: Sendable {}
	}

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.shortcutQueryChanged) { state, query in
			state.shortcutQuery = query
			return .none
		}

		Pullback(\.ui.selectKeyboardCommand) { state, command in
			state.select(command)
			return .none
		}

		Pullback(\.ui.moveKeyboardSelection) { state, value in
			let (offset, commands) = value
			guard !commands.isEmpty, offset != 0 else { return .none }

			guard let index = state.selectedCommand.flatMap(commands.firstIndex(of:)) else {
				state.select(offset > 0 ? commands.first : commands.last)
				return .none
			}

			let moved = min(max(index + offset, 0), commands.count - 1)
			if moved != index { state.select(commands[moved]) }
			return .none
		}

		Pullback(\.ui.recordSelectedKeyboardShortcut) { state in
			guard let command = state.selectedCommand, state.recordingCommand == nil else { return .none }

			return .send(.ui(.recordKeyboardShortcut(command)))
		}

		Pullback(\.ui.keyboardRecordingLostFocus) { state, command in
			guard state.recordingCommand == command, state.shortcutConflict == nil else { return .none }

			// Whatever took the keys keeps them.
			state.endRecording(returningKeysToList: false)
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.recordKeyboardShortcut) { state, command in
			if let command {
				state.selectedCommand = command
				state.recordingCommand = command
				state.recordingAddsShortcut = false
			} else {
				state.endRecording()
			}
			state.shortcutConflict = nil
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.addKeyboardShortcut) { state, command in
			state.selectedCommand = command
			state.recordingCommand = command
			state.recordingAddsShortcut = true
			state.shortcutConflict = nil
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.assignKeyboardShortcut) { state, value in
			let (command, shortcut) = value
			state.shortcutConflict = nil
			state.shortcutConflictResets = false

			// A refused shortcut keeps recording, so trying again records instead of running a command.
			if let shortcut {
				guard shortcut.isValid, !shortcut.isReserved else {
					state.shortcutError = String.localized(
						shortcut.isReserved
						? .appUI.settings.shortcutReserved
						: .appUI.settings.shortcutInvalid
					)
					return .none
				}
				if !state.keyboardShortcuts.conflicts(for: shortcut, excluding: command).isEmpty {
					state.shortcutConflict = .init(command: command, shortcut: shortcut)
					return .none
				}
			}

			// Keyboard shortcuts are a shared key: AppFeature saves their edits.
			let adds = state.recordingAddsShortcut && state.recordingCommand == command
			state.$keyboardShortcuts.withLock { bindings in
				if adds, let shortcut {
					bindings.addShortcut(shortcut, for: command)
				} else {
					bindings.setShortcut(shortcut, for: command)
				}
			}
			state.endRecording()
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.replaceKeyboardShortcut) { state in
			guard let pending = state.shortcutConflict, let shortcut = pending.shortcut
			else { return .none }

			let adds = state.recordingAddsShortcut && state.recordingCommand == pending.command
			let resets = state.shortcutConflictResets
			state.shortcutConflictResets = false

			state.$keyboardShortcuts.withLock { bindings in
				let restored = resets ? pending.command.defaultShortcuts : [shortcut]
				for key in restored {
					for conflict in bindings.conflicts(for: key, excluding: pending.command) {
						bindings.removeShortcut(key, for: conflict)
					}
				}
				if resets {
					bindings.removeAll { $0.command == pending.command }
				} else if adds {
					bindings.addShortcut(shortcut, for: pending.command)
				} else {
					bindings.setShortcut(shortcut, for: pending.command)
				}
			}
			state.endRecording()
			state.shortcutConflict = nil
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.cancelKeyboardConflict) { state in
			state.shortcutConflict = nil
			state.shortcutConflictResets = false
			return .none
		}

		Pullback(\.ui.resetKeyboardShortcut) { state, command in
			state.endRecording()
			state.shortcutError = nil

			// The panel shows the command, so a conflict with its defaults is asked about there.
			state.selectedCommand = command
			let conflictingShortcut = command.defaultShortcuts.first { shortcut in
				!state.keyboardShortcuts.conflicts(for: shortcut, excluding: command).isEmpty
			}

			if let conflictingShortcut {
				state.shortcutConflict = .init(command: command, shortcut: conflictingShortcut)
				state.shortcutConflictResets = true
				return .none
			}
			state.$keyboardShortcuts.withLock { $0.removeAll { $0.command == command } }
			return .none
		}

		Pullback(\.ui.resetKeyboardShortcuts) { state in
			state.$keyboardShortcuts.withLock { $0 = [] }

			// The page's reset starts over: every command's Conflict resolution too (DEV-1332).
			state.$shortcutConflictChoices.withLock { $0 = [] }
			state.endRecording()
			state.shortcutConflict = nil
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.commandAliasChanged) { state, value in
			let (command, text) = value
			state.aliasError = nil
			guard let alias = CommandAlias.normalized(text) else {
				state.$commandAliases.withLock { $0.setAlias(nil, for: command) }
				return .none
			}
			guard CommandAlias(command: command, alias: alias).isValid else {
				state.aliasError = .init(command: command, message: String.localized(.appUI.settings.aliasInvalid))
				return .none
			}
			if let owner = state.commandAliases.command(forAlias: alias), owner != command {
				state.aliasError = .init(command: command, message: String.localized(.appUI.settings.aliasTaken(owner.title)))
				return .none
			}

			// A shared key: AppFeature saves the edit.
			state.$commandAliases.withLock { $0.setAlias(alias, for: command) }
			return .none
		}

		Pullback(\.ui.shortcutConflictResolutionChanged) { state, value in
			let (command, resolution) = value
			guard command.offersConflictResolution(
				shortcuts: state.keyboardShortcuts.shortcuts(for: command),
				followsAllKeys: state.followsAllShortcutKeys
			)
			else { return .none }

			// A shared key kept on this Mac; only a choice other than the default is stored.
			state.$shortcutConflictChoices.withLock { $0.setResolution(resolution, for: command) }
			return .none
		}

		// A shared key: AppFeature registers the shortcut when it changes.
		Pullback(\.ui.globalLittleArxEnabled) { state, enabled in
			state.$linkClicks.withLock { $0.globalLittleArxEnabled = enabled }
			return .none
		}

		Pullback(\.event.followsAllShortcutKeys) { state, follows in
			state.followsAllShortcutKeys = follows
			return .none
		}
	}
}

extension SettingsShortcuts.State {
	/// Shows `command` in the panel, and ends the recording, the conflict and the errors on screen.
	fileprivate mutating func select(_ command: BrowserCommand?) {
		selectedCommand = command
		endRecording()
		shortcutConflict = nil
		shortcutConflictResets = false
		shortcutError = nil
		aliasError = nil
	}

	/// Ends a recording, if there is one. The list gets the keys back unless something else has
	/// taken them.
	fileprivate mutating func endRecording(returningKeysToList: Bool = true) {
		guard recordingCommand != nil else { return }

		recordingCommand = nil
		recordingAddsShortcut = false
		if returningKeysToList { listFocusRequests += 1 }
	}
}
