import AgentClient
import AppUI
import Foundation

/// A whole chat as Markdown, for Copy Conversation (DEV-1460): the title, then each turn under a
/// small heading naming who wrote it, the person's attachments and the browser tools an answer
/// used as notes in italics, and every answer's Markdown as written, code blocks and all.
///
/// ```markdown
/// # Sign in with Google
///
/// ### You
///
/// Why does the button do nothing?
///
/// *Attached: Tripo*
///
/// ### Claude
///
/// *Used: inspect*
///
/// The click opens a pop-up …
/// ```
internal enum ChatTranscriptMarkdown {
	internal static func markdown(_ conversation: AgentConversation) -> String {
		var parts: [String] = []
		let title: String = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !title.isEmpty {
			parts.append("# \(title)")
		}
		for message in conversation.messages {
			parts.append(contentsOf: Self.parts(message, provider: conversation.provider))
		}
		return parts.joined(separator: "\n\n") + "\n"
	}

	private static func parts(
		_ message: AgentMessage,
		provider: AgentProvider
	) -> [String] {
		var parts: [String] = []
		let text: String = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
		switch message.role {
		case .user:
			parts.append("### \(String.localized(.appUI.chat.transcriptYou))")
			if !text.isEmpty {
				parts.append(text)
			}
			if !message.attachments.isEmpty {
				let labels: String = message.attachments.map(\.label).formatted(.list(type: .and))
				parts.append("*\(String.localized(.appUI.chat.transcriptAttached(labels)))*")
			}

		case .assistant:
			parts.append("### \(provider.title)")
			if let note = ChatStudioTools.summary(message.tools, turn: nil) {
				parts.append("*\(note)*")
			}
			if !text.isEmpty {
				parts.append(text)
			}
		}
		return parts
	}
}
