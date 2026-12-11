import AgentClient
import AppUI
import BrowserCore
import Foundation

/// A prompt a new chat offers above the composer, about the tab the window shows.
///
/// Picking one attaches that tab and sends the prompt, so the assistant reads the page
/// only when the person chose to ask about it.
public struct ChatSuggestion: Equatable, Identifiable, Sendable {
	/// What the prompt asks about the page, so a tap can ask it about the page focused when
	/// it's made (DEV-835): one of Arx's AI commands, or one of the person's (DEV-1512), which
	/// it carries so the prompt can be made again for another page.
	public enum Kind: Equatable, Sendable {
		case builtIn(BuiltInAICommand)
		case custom(AICommand)

		public static let summarize: Self = .builtIn(.summarize)
		public static let takeaways: Self = .builtIn(.takeaways)
		public static let explain: Self = .builtIn(.explain)
	}

	public var kind: Kind
	public var prompt: String
	public var tab: AgentContextAttachment.Tab

	/// The text selected on the page, attached with it, for a command whose prompt names
	/// `{selection}` (DEV-1518). Nil when there was none to read.
	public var selection: String?

	public init(
		kind: Kind,
		prompt: String,
		tab: AgentContextAttachment.Tab,
		selection: String? = nil
	) {
		self.kind = kind
		self.prompt = prompt
		self.tab = tab
		self.selection = selection
	}

	/// Whether running it reads the page's selection: a command of the person's that names
	/// `{selection}`. Arx's own commands never read it.
	public var usesSelection: Bool {
		switch kind {
		case .builtIn: false
		case let .custom(command): command.usesSelection
		}
	}

	/// What it attaches: the page, and the selection when one was read.
	public var attachments: [AgentContextAttachment] {
		var attachments: [AgentContextAttachment] = [.tabs([tab])]
		if let selection { attachments.append(.selection(text: selection, url: tab.url)) }
		return attachments
	}

	/// The same request with the page's selection read just now (DEV-1518): its prompt names the
	/// attachment, or the selection on the page when `selection` is nil.
	public func reading(_ selection: String?) -> Self {
		guard usesSelection else { return self }
		return Self.make(kind, for: tab, selection: selection) ?? self
	}

	public var id: String { prompt }

	/// The command's name, as the chat lists a custom command's suggestion. Built-in ones list
	/// their whole prompt, as before custom commands.
	public var title: String {
		switch kind {
		case .builtIn: prompt
		case let .custom(command): command.name
		}
	}

	/// The symbol a custom command's suggestion shows.
	public var symbol: String? {
		switch kind {
		case .builtIn: nil
		case let .custom(command): command.displaySymbol
		}
	}

	/// The same request about `tab`: its prompt names that page. `nil` when `tab` offers no
	/// suggestions, such as a new tab.
	public func retargeted(to tab: AgentContextAttachment.Tab) -> Self? {
		guard tab != self.tab
		else { return self }

		return Self.make(kind, for: tab)
	}

	/// Arx's three prompts built from a page's title and site, then one per command of the
	/// person's (DEV-1512). None for pages that aren't on the web, such as a new tab.
	public static func suggestions(
		for tab: AgentContextAttachment.Tab,
		commands: [AICommand] = []
	) -> [Self] {
		let kinds: [Kind] = BuiltInAICommand.allCases.map(Kind.builtIn) + commands.map(Kind.custom)
		return kinds.compactMap { make($0, for: tab) }
	}

	/// The request `kind` makes about `tab`, or `nil` for a page that isn't on the web. `selection`
	/// is the page's selected text, kept only for a command that names `{selection}`.
	public static func make(
		_ kind: Kind,
		for tab: AgentContextAttachment.Tab,
		selection: String? = nil
	) -> Self? {
		guard
			let url = URL(string: tab.url),
			let scheme = url.scheme?.lowercased(),
			["http", "https"].contains(scheme),
			let site = site(url)
		else { return nil }

		let title: String = tab.title
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.split(whereSeparator: \.isNewline)
			.first
			.map(String.init) ?? ""
		let subject: String = title.isEmpty || title == tab.url ? site : shortened(title)

		let attached: String?
		let prompt: String
		switch kind {
		case let .builtIn(command):
			attached = nil
			prompt = command.prompt(subject: subject, site: site)
		case let .custom(command):
			let text = selection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			attached = command.usesSelection && !text.isEmpty ? text : nil
			prompt = command.rendered(
				title: subject,
				url: tab.url,
				selection: attached == nil ? AICommand.selectionPhrase : AICommand.attachedSelectionPhrase
			)
		}
		guard !prompt.isEmpty else { return nil }

		return Self(kind: kind, prompt: prompt, tab: tab, selection: attached)
	}

	/// The host without "www.", as people name a site.
	private static func site(_ url: URL) -> String? {
		guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty
		else { return nil }

		return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
	}

	private static func shortened(_ title: String) -> String {
		guard title.count > titleLimit
		else { return title }

		return String(title.prefix(titleLimit - 1)) + "…"
	}

	private static let titleLimit: Int = 60
}
