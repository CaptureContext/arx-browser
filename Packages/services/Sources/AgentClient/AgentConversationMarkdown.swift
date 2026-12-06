import Foundation

/// A chat as Markdown (DEV-1461): the one export every caller shares, the assistant's
/// `browser_save_file` and the chat's own copy and save actions alike.
///
/// The title is the heading, then the provider, model and start date, then each message under
/// its speaker. `toolNote` can add an italic line under an answer's heading, such as the browser
/// tools it used, and `attached` words the line that names each attachment. Attached context is
/// named, never inlined: a page's text or a file's contents stay out of the export, as they stay
/// out of saved chats. A reply still empty while its turn starts is left out.
extension AgentConversation {
	public func markdown(
		you: String = "You",
		assistant: String = "Assistant",
		toolNote: (AgentMessage) -> String? = { _ in nil },
		attached: (String) -> String = { "Attached: \($0)" }
	) -> String {
		var lines: [String] = ["# \(Self.singleLine(title))", ""]

		var about: [String] = [Self.providerName(provider)]
		if let modelID, !modelID.isEmpty {
			about.append(modelID)
		}
		about.append(Self.date(createdAt))
		lines.append("_\(about.joined(separator: " · "))_")

		for message in messages {
			let isEmptyReply = message.role == .assistant
				&& message.text.isEmpty
				&& message.tools.isEmpty
				&& message.attachments.isEmpty
			if isEmptyReply { continue }

			lines.append("")
			lines.append("## \(message.role == .user ? you : assistant)")
			lines.append("")

			if message.role == .assistant, let note = toolNote(message).map(Self.singleLine), !note.isEmpty {
				lines.append("*\(note)*")
				lines.append("")
			}

			let names = message.attachments.map(Self.name)
			if !names.isEmpty {
				lines.append(contentsOf: names.map { "> " + attached($0) })
				lines.append("")
			}

			let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
			if !text.isEmpty {
				lines.append(text)
			}
		}

		return lines.joined(separator: "\n") + "\n"
	}

	private static func providerName(_ provider: AgentProvider) -> String {
		switch provider {
		case .claude: "Claude"
		case .openAI: "ChatGPT"
		default: provider.rawValue
		}
	}

	/// A fixed, locale-free form, so the same chat always exports the same text.
	private static func date(_ date: Date) -> String {
		date.formatted(.iso8601.year().month().day().dateSeparator(.dash))
	}

	private static func name(_ attachment: AgentContextAttachment) -> String {
		switch attachment {
		case let .page(title, url, _):
			link(title, url)

		case let .selection(_, url):
			"a selection from \(url)"

		case let .tabs(tabs):
			tabs.map { link($0.title, $0.url) }.joined(separator: ", ")

		case let .file(file):
			singleLine(file.name)
		}
	}

	private static func link(_ title: String, _ url: String) -> String {
		let title = singleLine(title)
		guard !url.isEmpty else { return title }
		return "[\(title.isEmpty ? url : title)](\(url))"
	}

	private static func singleLine(_ text: String) -> String {
		text
			.components(separatedBy: .newlines)
			.joined(separator: " ")
			.trimmingCharacters(in: .whitespaces)
	}
}
