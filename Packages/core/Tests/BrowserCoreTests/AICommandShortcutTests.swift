@testable import BrowserCore
import CustomDump
import Foundation
import Testing

/// DEV-1518: the keys that run AI commands never take a browser command's or the text menu's, and
/// one command's keys are never another's.
internal struct AICommandShortcutTests {
	private let summarize: AICommandReference = .builtIn(.summarize)
	private let custom: AICommandReference = .custom(UUID(uuidString: "00000000-0000-0000-0000-0000000015A1")!)
	private let keys: KeyboardShortcut = .init(key: "1", modifiers: [.command, .option, .control])

	@Test
	internal func aShortcutIsSetReplacedAndRemoved() {
		var shortcuts: [AICommandShortcut] = []
		shortcuts.setShortcut(keys, for: summarize)
		#expect(shortcuts.shortcut(for: summarize) == keys)
		#expect(shortcuts.command(for: keys) == summarize)

		let other = KeyboardShortcut(key: "2", modifiers: [.command, .option, .control])
		shortcuts.setShortcut(other, for: summarize)
		expectNoDifference(shortcuts, [.init(command: summarize, shortcut: other)])

		shortcuts.setShortcut(nil, for: summarize)
		#expect(shortcuts.isEmpty)
	}

	@Test
	internal func aBrowserCommandsKeysStayItsOwn() throws {
		let command = try #require(BrowserCommand.allCases.first { !$0.defaultShortcuts.isEmpty })
		let taken = try #require(command.defaultShortcuts.first)
		let shortcuts: [AICommandShortcut] = []
		#expect(shortcuts.failure(binding: taken, to: summarize, browserCommands: []) == .takenByCommand(command))

		// Once the person takes the keys off that command, an AI command may have them.
		let bindings: [ShortcutBinding] = [.init(command: command, shortcut: nil)]
		#expect(shortcuts.failure(binding: taken, to: summarize, browserCommands: bindings) == nil)
	}

	@Test
	internal func textMenuReservedAndInvalidKeysAreRefused() {
		let shortcuts: [AICommandShortcut] = []
		#expect(shortcuts.failure(binding: .useSelectionForFind, to: summarize, browserCommands: []) == .takenByCommand(nil))
		#expect(shortcuts.failure(binding: .init(key: "c"), to: summarize, browserCommands: []) == .reserved)
		#expect(shortcuts.failure(binding: .init(key: "a", modifiers: [.shift]), to: summarize, browserCommands: []) == .invalid)
	}

	@Test
	internal func anotherAICommandsKeysAreRefused() {
		let shortcuts: [AICommandShortcut] = [.init(command: summarize, shortcut: keys)]
		#expect(shortcuts.failure(binding: keys, to: custom, browserCommands: []) == .takenByAICommand(summarize))
		#expect(shortcuts.failure(binding: keys, to: summarize, browserCommands: []) == nil)
	}

	@Test
	internal func aRemovedCommandsKeysGo() {
		var shortcuts: [AICommandShortcut] = [.init(command: summarize, shortcut: keys), .init(command: custom, shortcut: .init(key: "2", modifiers: [.command, .option, .control]))]
		shortcuts.removeMissing([])
		expectNoDifference(shortcuts, [.init(command: summarize, shortcut: keys)])
	}

	@Test
	internal func preferencesValidateAndRoundTrip() throws {
		var preferences = BrowserPreferences()
		preferences.aiCommandShortcuts = [.init(command: summarize, shortcut: keys)]
		try preferences.validate()
		let decoded = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(preferences))
		expectNoDifference(decoded.aiCommandShortcuts, preferences.aiCommandShortcuts)

		preferences.aiCommandShortcuts.append(.init(command: custom, shortcut: keys))
		#expect(throws: AICommandShortcut.Failure.duplicate) { try preferences.validate() }
	}

	@Test
	internal func preferencesFromBeforeTheFeatureHaveNone() throws {
		let data = try JSONEncoder().encode(BrowserPreferences())
		var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
		object.removeValue(forKey: "aiCommandShortcuts")
		let decoded = try JSONDecoder().decode(BrowserPreferences.self, from: JSONSerialization.data(withJSONObject: object))
		#expect(decoded.aiCommandShortcuts.isEmpty)
	}

	@Test
	internal func onlyACommandNamingTheSelectionReadsIt() {
		#expect(AICommand(id: UUID(), name: "a", prompt: "Translate {selection}").usesSelection)
		#expect(!AICommand(id: UUID(), name: "a", prompt: "Summarize {page}").usesSelection)
	}
}
