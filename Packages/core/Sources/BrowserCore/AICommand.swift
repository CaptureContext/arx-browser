import Foundation

/// A named prompt the assistant runs on the page a window shows (DEV-1512): Settings › Assistant ›
/// AI Commands lists Arx's own commands and the person's, and the command bar and a new chat run
/// them. Running one attaches the page and sends the prompt, so the assistant reads a page only
/// because the person asked about it.
///
/// The person's commands are app-wide, like search shortcuts and command aliases, not a profile's:
/// a command is only a prompt, and holds nothing of a profile's (no cookies, passwords, sessions or
/// pages). Running one attaches the window's own page and goes to that profile's assistant, so
/// nothing crosses between profiles. They stay on this Mac, in no synced preference domain.
public struct AICommand: Codable, Equatable, Identifiable, Sendable {
	public var id: UUID
	public var name: String

	/// The prompt, with ``Placeholder``s such as `{page}` filled in when it runs.
	public var prompt: String

	/// An SF Symbol for its rows, or nil for the command default.
	public var symbol: String?

	public init(
		id: UUID,
		name: String,
		prompt: String,
		symbol: String? = nil
	) {
		self.id = id
		self.name = name
		self.prompt = prompt
		self.symbol = symbol
	}

	/// What a command's prompt can name, filled in when it runs.
	public enum Placeholder: String, CaseIterable, Sendable {
		/// The page's title, or its site when it has none.
		case page

		/// The page's address.
		case url

		/// The text selected on the page (DEV-1518). Arx reads it when the command runs and
		/// attaches it to the message, and the prompt names the attachment. When there's none to
		/// read (nothing selected, a text field's selection, an engine that can't), the prompt names
		/// the selection and the assistant reads it with its own browser tools when it may.
		case selection

		public var token: String { "{\(rawValue)}" }
	}

	/// The symbol rows show for a command without one.
	public static let defaultSymbol: String = "wand.and.stars"

	public enum Failure: Error, Equatable, Sendable {
		case emptyName
		case emptyPrompt
		case tooLong
		case duplicateID
	}

	/// The longest prompt a command keeps, so a pasted page can't become one.
	public static let promptLimit: Int = 4000

	/// The longest name a command keeps, which the command bar shows as a row's title.
	public static let nameLimit: Int = 80

	public func validate() throws {
		let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty else { throw Failure.emptyName }
		guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.emptyPrompt }
		guard name.count <= Self.nameLimit, prompt.count <= Self.promptLimit else { throw Failure.tooLong }
	}

	/// Whether the prompt names `{selection}`: only then does running it read the page's selection.
	public var usesSelection: Bool {
		prompt.contains(Placeholder.selection.token)
	}

	/// The prompt for a page, its placeholders filled in. `selection` is what `{selection}` becomes:
	/// words naming the attached selection, or the selection on the page when none is attached.
	public func rendered(
		title: String,
		url: String,
		selection: String
	) -> String {
		Self.render(prompt, title: title, url: url, selection: selection)
	}

	internal static func render(
		_ prompt: String,
		title: String,
		url: String,
		selection: String
	) -> String {
		prompt
			.replacingOccurrences(of: Placeholder.page.token, with: title)
			.replacingOccurrences(of: Placeholder.url.token, with: url)
			.replacingOccurrences(of: Placeholder.selection.token, with: selection)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// A new command's starting draft.
	public static func draft(id: UUID) -> Self {
		.init(id: id, name: "", prompt: "")
	}
}

/// Arx's own AI commands, which the new chat already suggested (DEV-835) before custom commands
/// existed. Their names and prompts are AppUI's, in the person's language.
public enum BuiltInAICommand: String, CaseIterable, Codable, Sendable {
	case summarize
	case takeaways
	case explain

	public var symbol: String {
		switch self {
		case .summarize: "text.append"
		case .takeaways: "list.bullet"
		case .explain: "questionmark.bubble"
		}
	}
}

/// Which AI command: one of Arx's or one of the person's.
public enum AICommandReference: Hashable, Codable, Sendable {
	case builtIn(BuiltInAICommand)
	case custom(UUID)

	/// A stable string for command bar rows and tests.
	public var id: String {
		switch self {
		case let .builtIn(command): "ai-" + command.rawValue
		case let .custom(id): "ai-" + id.uuidString.lowercased()
		}
	}
}

extension Array where Element == AICommand {
	/// Every command valid, and no ID twice.
	public func validate() throws {
		var ids: Set<UUID> = []
		for command in self {
			try command.validate()
			guard ids.insert(command.id).inserted else { throw AICommand.Failure.duplicateID }
		}
	}

	/// Moves the command with `id` one place up (`offset` -1) or down (+1). Nothing at an end.
	public mutating func move(
		_ id: UUID,
		by offset: Int
	) {
		guard
			let index = firstIndex(where: { $0.id == id }),
			indices.contains(index + offset)
		else { return }

		swapAt(index, index + offset)
	}
}
