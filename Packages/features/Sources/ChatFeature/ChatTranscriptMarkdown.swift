import AgentClient
import AppUI
import Foundation

/// A whole chat as Markdown, in the person's language: Copy Conversation (DEV-1460) and the
/// assistant's `browser_save_file` with `conversation: true` (DEV-1461) both write this, through
/// the one exporter, `AgentConversation.markdown`. The title, the provider, model and date, then
/// each message under a heading naming who wrote it, the attachments it named, the browser tools
/// an answer used as a note in italics, and every answer's Markdown as written, code blocks and all.
///
/// ```markdown
/// # Sign in with Google
///
/// _Claude · 2027-01-15_
///
/// ## You
///
/// > Attached: [Tripo](https://www.tripo3d.ai)
///
/// Why does the button do nothing?
///
/// ## Claude
///
/// *Used: inspect*
///
/// The click opens a pop-up …
/// ```
public enum ChatTranscriptMarkdown {
	public static func markdown(_ conversation: AgentConversation) -> String {
		conversation.markdown(
			you: String.localized(.appUI.chat.transcriptYou),
			assistant: conversation.provider.title,
			toolNote: { message in ChatStudioTools.summary(message.tools, turn: nil) },
			attached: { name in String.localized(.appUI.chat.transcriptAttached(name)) }
		)
	}
}
