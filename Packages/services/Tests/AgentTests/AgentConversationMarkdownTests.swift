import AgentClient
import BrowserCore
import CustomDump
import Foundation
import Testing

/// DEV-1461: the one Markdown export of a chat, shared by the assistant's `browser_save_file`
/// and the chat's own actions.
internal struct AgentConversationMarkdownTests {
	@Test
	internal func aChatExportsItsTitleDetailsAndMessagesInOrder() {
		let conversation = AgentConversation(
			id: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000001461")!),
			profileID: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
			provider: .claude,
			modelID: "claude-sonnet",
			title: "Trip\nplans",
			createdAt: Date(timeIntervalSince1970: 1_796_515_200),
			updatedAt: Date(timeIntervalSince1970: 1_796_515_300),
			messages: [
				.init(
					id: UUID(),
					role: .user,
					text: "Summarize this page.",
					attachments: [
						.page(title: "Lisbon", url: "https://example.com/lisbon", text: "Page text stays out."),
						.selection(text: "Selected text stays out.", url: "https://example.com/a"),
					],
					createdAt: Date(timeIntervalSince1970: 1_796_515_201)
				),
				.init(id: UUID(), role: .assistant, text: "  - Sunny\n- Hilly\n", createdAt: Date(timeIntervalSince1970: 1_796_515_202)),
				.init(id: UUID(), role: .user, text: "Thanks", createdAt: Date(timeIntervalSince1970: 1_796_515_203)),
				// A reply whose turn is only starting.
				.init(id: UUID(), role: .assistant, text: "", createdAt: Date(timeIntervalSince1970: 1_796_515_204)),
			]
		)

		expectNoDifference(conversation.markdown(), """
		# Trip plans

		_Claude · claude-sonnet · 2026-12-06_

		## You

		> Attached: [Lisbon](https://example.com/lisbon)
		> Attached: a selection from https://example.com/a

		Summarize this page.

		## Assistant

		- Sunny
		- Hilly

		## You

		Thanks

		""")
		#expect(!conversation.markdown().contains("stays out"))
	}

	@Test
	internal func theSpeakersCanBeNamedInThePersonsLanguage() {
		let conversation = AgentConversation(
			id: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			provider: .openAI,
			title: "Hallo",
			createdAt: Date(timeIntervalSince1970: 1_796_515_200),
			updatedAt: Date(timeIntervalSince1970: 1_796_515_200),
			messages: [
				.init(id: UUID(), role: .user, text: "Hi", createdAt: Date(timeIntervalSince1970: 1_796_515_200)),
				.init(id: UUID(), role: .assistant, text: "Hallo!", createdAt: Date(timeIntervalSince1970: 1_796_515_200)),
			]
		)
		let markdown = conversation.markdown(you: "Du", assistant: "Assistent")
		#expect(markdown.contains("## Du\n\nHi"))
		#expect(markdown.contains("## Assistent\n\nHallo!"))
		#expect(markdown.contains("_ChatGPT · 2026-12-06_"))
	}

	/// DEV-1460's copy names the tools an answer used and words the attachment line itself.
	@Test
	internal func anAnswerCanCarryAToolNoteAndAttachmentsTheirOwnWords() {
		let conversation = AgentConversation(
			id: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			provider: .claude,
			title: "Tabs",
			createdAt: Date(timeIntervalSince1970: 1_796_515_200),
			updatedAt: Date(timeIntervalSince1970: 1_796_515_200),
			messages: [
				.init(
					id: UUID(),
					role: .user,
					text: "Which tabs?",
					attachments: [.tabs([.init(title: "A", url: "https://a.example")])],
					createdAt: Date(timeIntervalSince1970: 1_796_515_200)
				),
				.init(id: UUID(), role: .assistant, text: "Two.", createdAt: Date(timeIntervalSince1970: 1_796_515_200)),
			]
		)
		let markdown = conversation.markdown(
			toolNote: { $0.role == .assistant ? "Used: inspect and run" : nil },
			attached: { "Angehängt: \($0)" }
		)
		#expect(markdown.contains("## You\n\n> Angehängt: [A](https://a.example)\n\nWhich tabs?"))
		#expect(markdown.contains("## Assistant\n\n*Used: inspect and run*\n\nTwo."))
	}
}
