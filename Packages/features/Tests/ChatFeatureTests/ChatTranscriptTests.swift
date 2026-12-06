import AgentClient
import AppKit
import CustomDump
import Foundation
import Testing

@testable import ChatFeature

/// DEV-1460: the whole chat copies as Markdown, and the transcript is one document a selection
/// runs across.
@MainActor
@Suite
internal struct ChatTranscriptTests {
	private static let start: Date = .init(timeIntervalSince1970: 1_800_000_000)

	private static let conversation: AgentConversation = .init(
		id: AgentConversation.ID(1),
		profileID: ChatWorld.profileID,
		provider: .claude,
		title: "Sign in with Google",
		createdAt: start,
		updatedAt: start,
		messages: [
			.init(
				id: UUID(10),
				role: .user,
				text: "Why does the button\ndo nothing?",
				attachments: [.tabs([.init(title: "Tripo", url: "https://www.tripo3d.ai")])],
				createdAt: start
			),
			.init(
				id: UUID(11),
				role: .assistant,
				text: """
				The click opens a **pop-up**:

				- it's blocked
				- it closes

				```js
				window.open(url)
				```

				| Step | Result |
				| --- | :-: |
				| Click | Nothing |
				""",
				tools: [
					.init(id: "t1", name: "browser_inspect", input: "{}"),
					.init(id: "t2", name: "browser_inspect", input: "{}"),
					.init(id: "t3", name: "browser_run", input: "{}"),
				],
				createdAt: start
			),
			.init(id: UUID(12), role: .user, text: "Thanks", createdAt: start),
		]
	)

	// MARK: - Copy Conversation

	@Test
	internal func copyConversationWritesEveryTurnAsMarkdown() {
		expectNoDifference(
			ChatTranscriptMarkdown.markdown(Self.conversation),
			"""
			# Sign in with Google

			_Claude · 2027-01-15_

			## You

			> Attached: [Tripo](https://www.tripo3d.ai)

			Why does the button
			do nothing?

			## Claude

			*Used: inspect and run*

			The click opens a **pop-up**:

			- it's blocked
			- it closes

			```js
			window.open(url)
			```

			| Step | Result |
			| --- | :-: |
			| Click | Nothing |

			## You

			Thanks

			"""
		)
	}

	// MARK: - One document

	/// Selecting the whole transcript copies every message, the browser's work and every block,
	/// in order, as drawn: no icons, no code language rows, no room kept for buttons, a table's
	/// row on one line.
	@Test
	internal func selectingTheWholeTranscriptCopiesItAsDrawn() {
		let text: NSAttributedString = Self.document(width: 360).textStorage!
		let copied: String = ChatTranscriptNSTextView.copied(text, range: NSRange(location: 0, length: text.length))
		expectNoDifference(
			copied,
			"""
			Why does the button
			do nothing?
			Used: inspect and run
			The click opens a pop-up:
			•\tit's blocked
			•\tit closes
			window.open(url)
			Step\tResult
			Click\tNothing
			Thanks
			"""
		)
	}

	/// A selection from inside the person's message to inside the answer's list copies the text
	/// between, across both messages and the chip.
	@Test
	internal func aSelectionRunsAcrossMessagesAndBlocks() throws {
		let text: NSAttributedString = Self.document(width: 360).textStorage!
		let string: NSString = text.string as NSString
		let from: Int = string.range(of: "nothing").location
		let to: Int = NSMaxRange(string.range(of: "blocked"))
		expectNoDifference(
			ChatTranscriptNSTextView.copied(text, range: NSRange(location: from, length: to - from)),
			"""
			nothing?
			Used: inspect and run
			The click opens a pop-up:
			•\tit's blocked
			"""
		)
	}

	/// The person's cards hug their text at the trailing edge, the chip and code sit at the
	/// answer's leading edge, and the answer keeps room for its copy button.
	@Test
	internal func marksAreLaidOutWhereTheViewDrawsAroundThem() throws {
		let textView: ChatTranscriptNSTextView = Self.document(width: 360)
		let layout: ChatTranscriptLayout = .read(textView.layoutManager!, container: textView.textContainer!, width: 360)

		let cards: [ChatTranscriptLayout.Block] = layout.blocks.filter { $0.kind == .card }
		#expect(cards.count == 2)
		for card in cards {
			#expect(card.rect.maxX == 360)
			#expect(card.rect.minX >= ChatTranscriptMetrics.cardLeadingMargin)
		}

		// "Thanks" is short: its card is far narrower than the first message's.
		#expect(cards[1].rect.width < 100)
		#expect(cards[1].rect.width < cards[0].rect.width)

		let kinds: [String] = layout.blocks.map { block in
			switch block.kind {
			case .card: "card"
			case .attachments: "attachments"
			case .tools: "tools"
			case .code: "code"
			case .copyAnswer: "copy"
			case .rule: "rule"
			}
		}
		#expect(kinds == ["card", "attachments", "tools", "code", "copy", "card"])

		let code: ChatTranscriptLayout.Block = try #require(layout.blocks.first { if case .code = $0.kind { true } else { false } })
		#expect(code.kind == .code(text: "window.open(url)"))
		#expect(code.rect.minX == ChatTranscriptMetrics.answerInset)

		// Blocks follow the text down the transcript without overlapping.
		for (upper, lower) in zip(layout.blocks, layout.blocks.dropFirst()) {
			#expect(upper.rect.maxY <= lower.rect.minY + 1)
		}
		#expect(layout.answers.count == 1)
	}

	/// A reply being written rewrites only itself: the messages above keep their text.
	@Test
	internal func aStreamingReplyRewritesOnlyItself() {
		let coordinator: ChatTranscriptText.Coordinator = .init()
		let textView: ChatTranscriptNSTextView = .init()
		coordinator.textView = textView

		var reply: AgentMessage = .init(id: UUID(21), role: .assistant, text: "Hel", createdAt: Self.start)
		let question: AgentMessage = .init(id: UUID(20), role: .user, text: "Hi", createdAt: Self.start)
		coordinator.show([Self.entry(question), Self.entry(reply, isStreaming: true)])
		_ = coordinator.fit(width: 300)
		let card: NSRange = Self.range(of: "Hi", in: textView)

		reply.text = "Hello there"
		coordinator.show([Self.entry(question), Self.entry(reply, isStreaming: true)])
		#expect(textView.string == "Hi\nHello there")
		#expect(Self.range(of: "Hi", in: textView) == card)

		coordinator.show([Self.entry(question), Self.entry(reply)])
		#expect(ChatTranscriptNSTextView.copied(textView.textStorage!, range: NSRange(location: 0, length: textView.string.utf16.count)) == "Hi\nHello there\n")
	}

	// MARK: - Helpers

	private static func document(width: CGFloat) -> ChatTranscriptNSTextView {
		let coordinator: ChatTranscriptText.Coordinator = .init()
		let textView: ChatTranscriptNSTextView = .init()
		coordinator.textView = textView
		coordinator.show(conversation.messages.map { entry($0) })
		_ = coordinator.fit(width: width)
		return textView
	}

	private static func entry(
		_ message: AgentMessage,
		isStreaming: Bool = false
	) -> ChatTranscriptText.Entry {
		.init(
			message: message,
			tools: message.role == .assistant ? ChatTranscriptTools(message.tools, turn: nil) : nil,
			isStreaming: isStreaming,
			readBlocks: nil
		)
	}

	private static func range(
		of text: String,
		in textView: NSTextView
	) -> NSRange {
		(textView.string as NSString).range(of: text)
	}
}
