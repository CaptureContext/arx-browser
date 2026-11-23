import AppUI
import BrowserCore
import _ComposableArchitecture

/// Settings › Shortcuts: every command's shortcuts, recorded in a popover, with conflicts, Reset,
/// the alias field and the Conflict resolution picker (DEV-1332), and the list's search.
@Reducer
public struct SettingsShortcuts {
	@ObservableState
	public struct State: Equatable {
		public var selectedCommand: BrowserCommand?
		public var recordingCommand: BrowserCommand?

		/// The shortcut being recorded goes beside the command's others (DEV-920).
		public var recordingAddsShortcut: Bool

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

		public init(query: String = "") {
			self.selectedCommand = .newTab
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
			case selectKeyboardCommand(BrowserCommand)
			case recordKeyboardShortcut(BrowserCommand?)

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
			state.selectedCommand = command
			state.recordingCommand = nil
			state.shortcutConflict = nil
			state.shortcutError = nil
			return .none
		}

		Pullback(\.ui.recordKeyboardShortcut) { state, command in
			if let command { state.selectedCommand = command }
			state.recordingCommand = command
			state.recordingAddsShortcut = false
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
			state.recordingCommand = nil
			state.recordingAddsShortcut = false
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
			state.recordingCommand = nil
			state.recordingAddsShortcut = false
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
			state.recordingCommand = nil
			state.shortcutError = nil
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
			state.recordingCommand = nil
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

		Pullback(\.event.followsAllShortcutKeys) { state, follows in
			state.followsAllShortcutKeys = follows
			return .none
		}
	}
}
