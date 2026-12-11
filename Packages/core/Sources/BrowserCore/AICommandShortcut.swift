import Foundation

/// A key combination that runs an AI command (DEV-1518), bound in Settings › Shortcuts.
///
/// AI commands are the person's, not ``BrowserCommand``s, so they have no menu items: their keys
/// are matched after every menu item's and every browser command's, and never take one of theirs.
/// A binding names the command by ``AICommandReference``; one whose command was removed is
/// dropped. App-wide and kept on this Mac, like the commands themselves.
public struct AICommandShortcut: Codable, Equatable, Sendable {
	public var command: AICommandReference
	public var shortcut: KeyboardShortcut

	public init(
		command: AICommandReference,
		shortcut: KeyboardShortcut
	) {
		self.command = command
		self.shortcut = shortcut
	}

	/// Why a shortcut can't run an AI command.
	public enum Failure: Error, Equatable, Sendable {
		/// Not one Arx can bind.
		case invalid

		/// macOS's or a text field's (⌘Q, ⌘C, ⌘V…).
		case reserved

		/// A browser command's, or an Edit menu item's that a browser command could take.
		case takenByCommand(BrowserCommand?)

		/// Another AI command's.
		case takenByAICommand(AICommandReference)

		/// Two bindings for the same command, or the same keys twice.
		case duplicate
	}
}

extension Array where Element == AICommandShortcut {
	/// The command's shortcut, if it has one.
	public func shortcut(for command: AICommandReference) -> KeyboardShortcut? {
		first { $0.command == command }?.shortcut
	}

	/// The AI command `shortcut` runs, if any.
	public func command(for shortcut: KeyboardShortcut) -> AICommandReference? {
		first { $0.shortcut == shortcut }?.command
	}

	/// Gives the command `shortcut`, or takes its shortcut away with nil.
	public mutating func setShortcut(
		_ shortcut: KeyboardShortcut?,
		for command: AICommandReference
	) {
		removeAll { $0.command == command }
		if let shortcut { append(.init(command: command, shortcut: shortcut)) }
	}

	/// Drops the bindings of the person's commands that no longer exist.
	public mutating func removeMissing(_ commands: [AICommand]) {
		let ids = Set(commands.map(\.id))
		removeAll {
			guard case let .custom(id) = $0.command else { return false }
			return !ids.contains(id)
		}
	}

	/// Why `shortcut` can't run `command` with `browserCommands` bound as they are, or nil when
	/// it can. A browser command's keys, and the Edit menu's text keys, always stay theirs.
	public func failure(
		binding shortcut: KeyboardShortcut,
		to command: AICommandReference,
		browserCommands: [ShortcutBinding]
	) -> AICommandShortcut.Failure? {
		guard shortcut.isValid else { return .invalid }
		guard !shortcut.isReserved else { return .reserved }

		if let owner = browserCommands.command(for: shortcut) { return .takenByCommand(owner) }
		if KeyboardShortcut.textMenuKeys.contains(shortcut) { return .takenByCommand(nil) }
		if let owner = self.command(for: shortcut), owner != command { return .takenByAICommand(owner) }
		return nil
	}

	/// Every shortcut valid and unreserved, one per command, no keys twice.
	public func validate() throws {
		var commands: Set<AICommandReference> = []
		var shortcuts: Set<KeyboardShortcut> = []
		for binding in self {
			guard binding.shortcut.isValid else { throw AICommandShortcut.Failure.invalid }
			guard !binding.shortcut.isReserved else { throw AICommandShortcut.Failure.reserved }
			guard
				commands.insert(binding.command).inserted,
				shortcuts.insert(binding.shortcut).inserted
			else { throw AICommandShortcut.Failure.duplicate }
		}
	}
}
