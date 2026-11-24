import AppUI
import BrowserCore
import Foundation

/// A presentation projection of the application's command registry.
public struct SettingsShortcut: Equatable, Identifiable, Sendable {
	public let id: String
	public let title: String
	public let keys: String
	public let searchTerms: String

	/// Other text that finds it, such as the keys of a command it stands in for: Undo
	/// Organization Change has no shortcut of its own, but ⌘Z runs it (DEV-1341).
	public let keywords: String

	public init(
		id: String,
		title: String,
		keys: String,
		searchTerms: String,
		keywords: String = ""
	) {
		self.id = id
		self.title = title
		self.keys = keys
		self.searchTerms = searchTerms
		self.keywords = keywords
	}

	/// Undo and Redo, listed apart from the commands: macOS's own keys, which can't be rebound
	/// (DEV-1341).
	public static var undoAndRedo: [Self] {
		let undo = BrowserCore.KeyboardShortcut(key: "z")
		let redo = BrowserCore.KeyboardShortcut(key: "z", modifiers: [.command, .shift])
		return [
			.init(id: "undo", title: String.localized(.appUI.menu.undo), keys: undo.display, searchTerms: undo.searchTerms),
			.init(id: "redo", title: String.localized(.appUI.menu.redo), keys: redo.display, searchTerms: redo.searchTerms),
		]
	}

	public func matches(_ query: String) -> Bool {
		let terms: [String] = query
			.lowercased()
			.replacingOccurrences(of: "+", with: " ")
			.split(whereSeparator: \.isWhitespace)
			.map(String.init)
		let modifiers: Set<String> = ["cmd", "command", "option", "alt", "shift", "control", "ctrl"]

		if terms.contains(where: modifiers.contains) {
			let tokens = Set([searchTerms, keywords].joined(separator: " ").lowercased().split(separator: " ").map(String.init))
			return terms.allSatisfy(tokens.contains)
		}

		let searchable = [title, keys, keywords].joined(separator: " ")
		return terms.allSatisfy { searchable.localizedStandardContains($0) }
	}
}
