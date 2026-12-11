import BrowserCore
import Foundation
import SwiftUI

// What AI commands (DEV-1512) and automations (DEV-1513) show the person, in their language.
// BrowserCore keeps the models; their names and prompts live in AppUI's catalog.

extension BuiltInAICommand {
	/// The command's name, as the command bar and Settings list it.
	public var title: String {
		switch self {
		case .summarize: String.localized(.appUI.aiCommands.summarize)
		case .takeaways: String.localized(.appUI.aiCommands.takeaways)
		case .explain: String.localized(.appUI.aiCommands.explain)
		}
	}

	/// The prompt about a page: `subject` is its title, or its site when it has none, and `site`
	/// its host without "www.". The same words a new chat suggests (DEV-835).
	public func prompt(
		subject: String,
		site: String
	) -> String {
		switch self {
		case .summarize: String.localized(.appUI.chat.suggestionSummarize(subject))
		case .takeaways: String.localized(.appUI.chat.suggestionTakeaways(site))
		case .explain: String.localized(.appUI.chat.suggestionExplain(subject))
		}
	}
}

extension AICommand {
	/// The symbol its rows show.
	public var displaySymbol: String {
		symbol ?? Self.defaultSymbol
	}

	/// The symbols a person can pick for a command.
	public static let symbolChoices: [String] = [
		"wand.and.stars",
		"sparkles",
		"text.quote",
		"list.bullet.clipboard",
		"character.bubble",
		"lightbulb",
		"magnifyingglass",
		"pencil.line",
		"checklist",
		"envelope",
	]

	/// What `{selection}` becomes in a prompt when Arx couldn't read the page's selection: the
	/// assistant is told to read it itself, with its browser tools if it may.
	public static var selectionPhrase: String {
		String.localized(.appUI.aiCommands.selectionPhrase)
	}

	/// What `{selection}` becomes when the page's selection is attached to the message (DEV-1518).
	public static var attachedSelectionPhrase: String {
		String.localized(.appUI.aiCommands.attachedSelectionPhrase)
	}
}

extension AIAutomation {
	/// Its name: the default automations' in the person's language, the person's own as typed.
	public var displayName: String {
		switch id {
		case Self.defaults[0].id: String.localized(.appUI.aiAutomations.renamePinned)
		case Self.defaults[1].id: String.localized(.appUI.aiAutomations.renameWithAssistant)
		default: name
		}
	}
}

extension AIAutomation.Trigger {
	public var title: String {
		switch self {
		case .tabPinned: String.localized(.appUI.aiAutomations.triggerTabPinned)
		case .tabMenu: String.localized(.appUI.aiAutomations.triggerTabMenu)
		case .tabFavorited: String.localized(.appUI.aiAutomations.triggerTabFavorited)
		case .pageLoaded: String.localized(.appUI.aiAutomations.triggerPageLoaded)
		case .downloadFinished: String.localized(.appUI.aiAutomations.triggerDownloadFinished)
		}
	}

	/// The symbol Settings shows beside an automation with this trigger.
	public var symbol: String {
		switch self {
		case .tabPinned: "pin"
		case .tabMenu: "contextualmenu.and.cursorarrow"
		case .tabFavorited: "star"
		case .pageLoaded: "globe"
		case .downloadFinished: "arrow.down.circle"
		}
	}
}

extension AIAutomation.Action {
	public var title: String {
		switch self {
		case .renameTab: String.localized(.appUI.aiAutomations.actionRenameTab)
		case .moveTab: String.localized(.appUI.aiAutomations.actionMoveTab)
		case .notify: String.localized(.appUI.aiAutomations.actionNotify)
		}
	}
}

extension TemplatePlaceholder {
	/// An AI command's page title (DEV-1512).
	public static let aiPage: Self = .init(
		name: AICommand.Placeholder.page.rawValue,
		title: String.localized(.appUI.aiCommands.placeholderPage),
		symbol: "doc.text"
	)

	/// An AI command's page address.
	public static let aiURL: Self = .init(
		name: AICommand.Placeholder.url.rawValue,
		title: String.localized(.appUI.aiCommands.placeholderURL),
		symbol: "link"
	)

	/// An AI command's selected text.
	public static let aiSelection: Self = .init(
		name: AICommand.Placeholder.selection.rawValue,
		title: String.localized(.appUI.aiCommands.placeholderSelection),
		symbol: "selection.pin.in.out"
	)
}

/// An automation a tab's context menu offers (DEV-1513): one whose trigger is the tab menu,
/// switched on with automations allowed.
public struct SidebarTabAutomation: Equatable, Identifiable, Sendable {
	public var id: UUID
	public var title: String

	public init(
		id: UUID,
		title: String
	) {
		self.id = id
		self.title = title
	}

	/// The menu's automations for `preferences`: none while automations aren't allowed.
	public static func menu(_ preferences: AIAutomationPreferences) -> [Self] {
		preferences.active(for: .tabMenu).map { .init(id: $0.id, title: $0.displayName) }
	}
}

extension EnvironmentValues {
	/// The automations tab context menus offer (DEV-1513). The window sets them from Settings.
	@Entry
	public var sidebarTabAutomations: [SidebarTabAutomation] = []
}
