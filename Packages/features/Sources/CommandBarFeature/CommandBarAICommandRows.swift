import AppUI
import BrowserCore
import Foundation

extension CommandBarFeature.Entry {
	/// An AI command's row (DEV-1512): its name, subtitled AI Command, found by its name, its
	/// prompt's words and "AI". Return runs it on the page the window shows.
	public init(
		aiCommand reference: AICommandReference,
		title: String,
		symbol: String,
		prompt: String? = nil,
		shortcut: BrowserCore.KeyboardShortcut? = nil
	) {
		self.init(
			presentation: .init(
				id: reference.id,
				title: title,
				subtitle: String.localized(.appUI.aiCommands.subtitle),
				actionTitle: String.localized(.appUI.aiCommands.run),
				symbol: symbol,
				shortcut: shortcut?.display
			),
			intent: .runAICommand(reference),
			keywords: [prompt].compactMap(\.self)
		)
	}

	/// The AI command rows a window lists over a web page: Arx's commands, then the person's, each
	/// with the keys that run it (DEV-1518).
	public static func aiCommands(
		_ commands: [AICommand],
		shortcuts: [AICommandShortcut] = []
	) -> [Self] {
		BuiltInAICommand.allCases.map { command in
			Self(
				aiCommand: .builtIn(command),
				title: command.title,
				symbol: command.symbol,
				shortcut: shortcuts.shortcut(for: .builtIn(command))
			)
		}
		+ commands.map { command in
			Self(
				aiCommand: .custom(command.id),
				title: command.name,
				symbol: command.displaySymbol,
				prompt: command.prompt,
				shortcut: shortcuts.shortcut(for: .custom(command.id))
			)
		}
	}
}
