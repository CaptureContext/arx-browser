import AgentClient
import AppKit
import AppUI
import BrowserCore
import SwiftUI

/// The transcript as one document (DEV-1460): a read-only text view holds every message's text,
/// so a selection runs across messages and blocks as in a document, and ⌘A and ⌘C take the whole
/// conversation. SwiftUI draws around the text where its marks are laid out: the person's cards
/// and a tool chip behind it, code grounds, quote bars and rules, and over it the attachment
/// chips and the copy buttons.
internal struct ChatTranscriptView: View {
	internal let messages: [AgentMessage]
	internal let turn: ChatTurn?
	internal let profileID: Profile.ID?

	@SwiftUI.State
	private var layout: ChatTranscriptLayout = .empty

	@SwiftUI.State
	private var hoveredAnswer: String?

	@SwiftUI.State
	private var copiedCode: String?

	/// Reads a long reply being written off the main actor, as `ChatMarkdownView` does.
	@SwiftUI.State
	private var reader: ChatMarkdownReader = .init()

	@Environment(\.openURL)
	private var openURL

	internal init(
		messages: [AgentMessage],
		turn: ChatTurn?,
		profileID: Profile.ID? = nil
	) {
		self.messages = messages
		self.turn = turn
		self.profileID = profileID
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: ChatTranscriptMetrics.answerSpacing) {
			ChatTranscriptText(
				entries: entries,
				onLayout: { layout = $0 },
				onLink: { url in openURL(url) }
			)
			.background(alignment: .topLeading) { backgrounds }
			.overlay(alignment: .topLeading) { overlays }
			.onContinuousHover { phase in
				switch phase {
				case let .active(point):
					hoveredAnswer = layout.answers.first { $0.rect.insetBy(dx: 0, dy: -4).contains(point) }?.id
				case .ended:
					hoveredAnswer = nil
				}
			}
			.padding(.top, ChatTranscriptMetrics.cardPadding.height + 1)
			.onChange(of: streamingSource, initial: true) {
				if let streamingSource, streamingSource.markdown.count > ChatMarkdownView.synchronousLength {
					reader.read(streamingSource)
				}
			}

			if let turn, let reply = messages.first(where: { $0.id == turn.replyID }) {
				ChatProgress(turn: turn, reply: reply)
					.padding(.horizontal, ChatTranscriptMetrics.answerInset)
			}
		}
		.foregroundStyle(BrowserTheme.text)
	}

	/// What the text view shows: each message with its Markdown read and its tools' note.
	private var entries: [ChatTranscriptText.Entry] {
		messages.map { message in
			let isStreaming: Bool = turn?.replyID == message.id
			return .init(
				message: message,
				tools: message.role == .assistant ? ChatTranscriptTools(message.tools, turn: isStreaming ? turn : nil) : nil,
				isStreaming: isStreaming,
				readBlocks: isStreaming ? streamingBlocks(message) : nil
			)
		}
	}

	private var streamingSource: ChatMarkdownReader.Source? {
		guard let turn, let reply = messages.first(where: { $0.id == turn.replyID })
		else { return nil }

		return .init(markdown: reply.text, isStreaming: true)
	}

	/// A long reply being written: its last blocks read off the main actor, or its text until
	/// the first read. Nil reads it on the spot.
	private func streamingBlocks(_ message: AgentMessage) -> [ChatMarkdown.Block]? {
		guard message.text.count > ChatMarkdownView.synchronousLength
		else { return nil }

		if let latest = reader.latest {
			return latest.blocks
		}
		return [.paragraph(AttributedString(message.text))]
	}

	// MARK: Drawn around the text

	private var backgrounds: some View {
		ZStack(alignment: .topLeading) {
			ForEach(layout.blocks) { block in
				switch block.kind {
				case .card:
					// The header's glass, so a message and the header's controls are one material.
					ArxGlassTile(cornerRadius: 14)
						.frame(width: block.rect.width, height: block.rect.height)
						.offset(x: block.rect.minX, y: block.rect.minY)

				case let .tools(isFailed):
					(isFailed ? Color.orange : Color.accentColor).opacity(0.1)
						.clipShape(.rect(cornerRadius: 8, style: .continuous))
						.frame(width: block.rect.width, height: block.rect.height)
						.offset(x: block.rect.minX, y: block.rect.minY)

				case .code:
					BrowserTheme.fill
						.clipShape(.rect(cornerRadius: 8, style: .continuous))
						.frame(width: block.rect.width, height: block.rect.height)
						.offset(x: block.rect.minX, y: block.rect.minY)

				case .rule:
					ChatMarkdownStyle.line
						.frame(width: block.rect.width, height: 1)
						.offset(x: block.rect.minX, y: block.rect.midY)

				case .attachments, .copyAnswer:
					EmptyView()
				}
			}
			ForEach(layout.quotes) { quote in
				Capsule()
					.fill(ChatMarkdownStyle.quoteBar)
					.frame(width: 2, height: quote.rect.height)
					.offset(x: quote.rect.minX, y: quote.rect.minY)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private var overlays: some View {
		ZStack(alignment: .topLeading) {
			ForEach(layout.blocks) { block in
				switch block.kind {
				case .attachments:
					if let message = messages.first(where: { $0.id == block.messageID }) {
						ChatAttachmentChips(attachments: message.attachments, profileID: profileID)
							.fixedSize(horizontal: true, vertical: false)
							.frame(width: max(0, block.rect.width - ChatTranscriptMetrics.cardLeadingMargin), alignment: .trailing)
							.frame(height: block.rect.height)
							.offset(x: block.rect.minX + ChatTranscriptMetrics.cardLeadingMargin, y: block.rect.minY)
					}

				case let .code(text):
					codeCopyButton(block, text: text)
						.offset(x: block.rect.maxX - 22, y: block.rect.minY + 4)

				case .copyAnswer:
					answerCopyButton(block)
						.offset(x: block.rect.minX, y: block.rect.minY + 1)

				case .card, .tools, .rule:
					EmptyView()
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
	}

	/// Copies a code block's text.
	private func codeCopyButton(
		_ block: ChatTranscriptLayout.Block,
		text: String
	) -> some View {
		let isCopied: Bool = copiedCode == block.id
		return Button {
			ChatPasteboard.copy(text)
			copiedCode = block.id
		} label: {
			Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
				.font(.system(size: ChatTranscriptMetrics.answerSize - 2.5, weight: .medium))
				.frame(width: 14, height: 14)
		}
		.buttonStyle(.arx(.plain, size: .small))
		.help(String.localized(.appUI.chat.copyCode))
		.accessibilityLabel(String.localized(isCopied ? .appUI.chat.codeCopied : .appUI.chat.copyCode))
		.task(id: isCopied) {
			guard isCopied
			else { return }

			try? await Task.sleep(for: .seconds(1.5))
			if copiedCode == block.id { copiedCode = nil }
		}
	}

	/// Copies the answer as it was written, Markdown and all; selecting its text copies what's
	/// drawn. It shows while the pointer is over the answer.
	private func answerCopyButton(_ block: ChatTranscriptLayout.Block) -> some View {
		let text: String = messages.first { $0.id == block.messageID }?.text ?? ""
		return Button {
			ChatPasteboard.copy(text)
		} label: {
			Image(systemName: "doc.on.doc")
				.font(.system(size: 11, weight: .medium))
				.frame(width: 14, height: 14)
		}
		.buttonStyle(.arx(.plain, size: .small))
		.help(String.localized(.appUI.chat.copyMessage))
		.accessibilityLabel(String.localized(.appUI.chat.copyMessage))
		.opacity(hoveredAnswer == block.messageID.uuidString ? 1 : 0)
	}
}

// MARK: - Layout

/// Where the transcript's marks landed once its text was laid out, in the text view's
/// coordinates: what SwiftUI draws around the text.
internal struct ChatTranscriptLayout: Equatable {
	internal struct Block: Identifiable, Equatable {
		internal var id: String
		internal var kind: ChatTranscriptBlock.Kind
		internal var messageID: UUID
		internal var rect: CGRect
	}

	internal struct Region: Identifiable, Equatable {
		internal var id: String
		internal var rect: CGRect
	}

	internal var blocks: [Block]
	internal var quotes: [Region]
	internal var answers: [Region]

	internal static let empty: Self = .init(blocks: [], quotes: [], answers: [])

	/// Reads the marks out of laid-out text `width` points wide.
	@MainActor
	internal static func read(
		_ layoutManager: NSLayoutManager,
		container: NSTextContainer,
		width: CGFloat
	) -> Self {
		guard let storage = layoutManager.textStorage, storage.length > 0
		else { return .empty }

		layoutManager.ensureLayout(for: container)
		let whole: NSRange = .init(location: 0, length: storage.length)
		var blocks: [Block] = []
		storage.enumerateAttribute(ChatTranscriptKey.block, in: whole) { value, range, _ in
			guard let block = value as? ChatTranscriptBlock
			else { return }

			let used: CGRect = usedRect(range, layoutManager: layoutManager, container: container)
			guard !used.isNull
			else { return }

			let rect: CGRect = switch block.kind {
			case .card:
				// Out to the trailing edge, whatever the text's width rounded to.
				CGRect(
					x: used.minX - ChatTranscriptMetrics.cardPadding.width,
					y: used.minY - ChatTranscriptMetrics.cardPadding.height,
					width: width - used.minX + ChatTranscriptMetrics.cardPadding.width,
					height: used.height + ChatTranscriptMetrics.cardPadding.height * 2
				)

			case .tools:
				used.insetBy(dx: -ChatTranscriptMetrics.chipPadding.width, dy: -ChatTranscriptMetrics.chipPadding.height)

			case .code:
				CGRect(
					x: block.leading,
					y: used.minY - ChatTranscriptMetrics.codeTop,
					width: max(0, width - block.leading - ChatTranscriptMetrics.answerInset),
					height: used.height + ChatTranscriptMetrics.codeTop + ChatTranscriptMetrics.codeBottom
				)

			case .attachments, .rule:
				CGRect(x: block.leading, y: used.minY, width: max(0, width - block.leading), height: used.height)

			case .copyAnswer:
				CGRect(x: block.leading, y: used.minY, width: 16, height: used.height)
			}
			blocks.append(.init(id: block.id, kind: block.kind, messageID: block.messageID, rect: rect.integral))
		}

		var quotes: [Region] = []
		storage.enumerateAttribute(ChatTranscriptKey.quote, in: whole) { value, range, _ in
			guard let x = value as? CGFloat
			else { return }

			let used: CGRect = usedRect(range, layoutManager: layoutManager, container: container)
			guard !used.isNull
			else { return }

			quotes.append(.init(id: "\(range.location)", rect: CGRect(x: x, y: used.minY, width: 2, height: used.height)))
		}

		var answers: [Region] = []
		storage.enumerateAttribute(ChatTranscriptKey.answer, in: whole) { value, range, _ in
			guard let id = value as? String
			else { return }

			let used: CGRect = usedRect(range, layoutManager: layoutManager, container: container)
			guard !used.isNull
			else { return }

			answers.append(.init(id: id, rect: CGRect(x: 0, y: used.minY, width: width, height: used.height)))
		}
		return .init(blocks: blocks, quotes: quotes, answers: answers)
	}

	/// The text's own area across the lines `range` lies on: no paragraph spacing, from where
	/// its text starts to where it ends.
	@MainActor
	internal static func usedRect(
		_ range: NSRange,
		layoutManager: NSLayoutManager,
		container: NSTextContainer
	) -> CGRect {
		let glyphs: NSRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
		var rect: CGRect = .null
		layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
			rect = rect.union(used)
		}
		return rect
	}
}

// MARK: - Text view

/// The read-only text view that holds the transcript, sized to its text at the width SwiftUI
/// proposes. Messages are written once and kept: a change rewrites the text from the first
/// message that changed, so a streaming reply rewrites only itself.
internal struct ChatTranscriptText: NSViewRepresentable {
	internal struct Entry: Equatable {
		internal var message: AgentMessage
		internal var tools: ChatTranscriptTools?
		internal var isStreaming: Bool

		/// Blocks read elsewhere, for a long reply being written; nil reads them here.
		internal var readBlocks: [ChatMarkdown.Block]?
	}

	internal let entries: [Entry]
	internal let onLayout: (ChatTranscriptLayout) -> Void
	internal let onLink: (URL) -> Void

	internal func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	internal func makeNSView(context: Context) -> ChatTranscriptNSTextView {
		let textView: ChatTranscriptNSTextView = .init()
		textView.delegate = context.coordinator
		context.coordinator.textView = textView
		return textView
	}

	internal func updateNSView(
		_ textView: ChatTranscriptNSTextView,
		context: Context
	) {
		context.coordinator.onLayout = onLayout
		context.coordinator.onLink = onLink
		context.coordinator.show(entries)
	}

	internal func sizeThatFits(
		_ proposal: ProposedViewSize,
		nsView textView: ChatTranscriptNSTextView,
		context: Context
	) -> CGSize? {
		guard let width = proposal.width, width.isFinite, width > 0
		else { return nil }

		return context.coordinator.fit(width: width)
	}

	@MainActor
	internal final class Coordinator: NSObject, NSTextViewDelegate {
		internal weak var textView: ChatTranscriptNSTextView?
		internal var onLayout: (ChatTranscriptLayout) -> Void = { _ in }
		internal var onLink: (URL) -> Void = { _ in }

		/// Each message's text as last written, in order.
		private var written: [(entry: Entry, text: NSAttributedString)] = []
		private var width: CGFloat = 0
		private var reported: ChatTranscriptLayout = .empty

		internal func show(_ entries: [Entry]) {
			guard let textView, let storage = textView.textStorage
			else { return }

			let unchanged: Int = zip(written, entries).prefix { $0.entry == $1 }.count
			guard unchanged < max(written.count, entries.count)
			else { return }

			let fresh: [(entry: Entry, text: NSAttributedString)] = entries[unchanged...].map { entry in
				(entry, Self.text(entry))
			}
			let kept: [(entry: Entry, text: NSAttributedString)] = Array(written.prefix(unchanged))
			let keptLength: Int = Self.joined(kept.map(\.text)).length

			// The tail from the first changed message, with the break that joins it to the rest.
			let tail: NSMutableAttributedString = .init(attributedString: Self.joined(fresh.map(\.text)))
			if keptLength > 0, tail.length > 0 {
				let attributes: [NSAttributedString.Key: Any] = ChatTranscriptDocument.lineBreak(
					storage.attributes(at: keptLength - 1, effectiveRange: nil)
				)
				tail.insert(NSAttributedString(string: "\n", attributes: attributes), at: 0)
			}
			storage.beginEditing()
			storage.replaceCharacters(in: NSRange(location: keptLength, length: storage.length - keptLength), with: tail)
			storage.endEditing()
			written = kept + fresh

			if width > 0 {
				fitCards(storage, width: width)
				report()
			}
		}

		internal func fit(width: CGFloat) -> CGSize {
			guard let textView, let storage = textView.textStorage, let layoutManager = textView.layoutManager, let container = textView.textContainer
			else { return .init(width: width, height: 0) }

			if width != self.width {
				self.width = width
				container.containerSize = .init(width: width, height: .greatestFiniteMagnitude)
				fitCards(storage, width: width)
			}
			layoutManager.ensureLayout(for: container)
			let used: CGRect = layoutManager.usedRect(for: container)
			report()
			return .init(width: width, height: max(0, used.maxY).rounded(.up))
		}

		/// The person's cards hug their text at the trailing side: each one's indent follows the
		/// width its text measures at.
		private func fitCards(
			_ storage: NSTextStorage,
			width: CGFloat
		) {
			var updates: [(NSRange, NSParagraphStyle)] = []
			storage.enumerateAttribute(ChatTranscriptKey.block, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
				guard let block = value as? ChatTranscriptBlock, block.kind == .card
				else { return }

				let text: NSMutableAttributedString = .init(attributedString: storage.attributedSubstring(from: range))
				text.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: text.length))
				let maxWidth: CGFloat = max(1, width - ChatTranscriptMetrics.cardLeadingMargin - ChatTranscriptMetrics.cardPadding.width * 2)
				let measured: CGRect = text.boundingRect(
					with: .init(width: maxWidth, height: .greatestFiniteMagnitude),
					options: [.usesLineFragmentOrigin, .usesFontLeading]
				)
				let indent: CGFloat = ChatTranscriptMetrics.cardIndent(width: width, textWidth: measured.width)
				guard
					let current = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
					current.headIndent != indent,
					let style = current.mutableCopy() as? NSMutableParagraphStyle
				else { return }

				style.firstLineHeadIndent = indent
				style.headIndent = indent
				updates.append((range, style))
			}
			guard !updates.isEmpty
			else { return }

			storage.beginEditing()
			for (range, style) in updates {
				storage.addAttribute(.paragraphStyle, value: style, range: range)
			}
			storage.endEditing()
		}

		/// Tells SwiftUI where the marks are, once they've moved, after this update.
		private func report() {
			guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer
			else { return }

			let layout: ChatTranscriptLayout = .read(layoutManager, container: container, width: width)
			guard layout != reported
			else { return }

			reported = layout
			// Not during SwiftUI's update, which may not change state: on the run loop's next turn.
			// A run loop block, unlike the main queue or a main-actor task, also runs when a caller
			// that's already on the main queue runs the loop itself, as the snapshot tests do.
			nonisolated(unsafe) let onLayout = self.onLayout
			RunLoop.main.perform(inModes: [.common]) {
				MainActor.assumeIsolated { onLayout(layout) }
			}
		}

		internal func textView(
			_ textView: NSTextView,
			clickedOnLink link: Any,
			at charIndex: Int
		) -> Bool {
			// Only web links are written as links; anything else is never opened.
			if let url = link as? URL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
				onLink(url)
			}
			return true
		}

		private static func text(_ entry: Entry) -> NSAttributedString {
			let blocks: [ChatMarkdown.Block] = entry.message.role == .assistant
				? entry.readBlocks ?? ChatMarkdown.blocks(entry.message.text, isStreaming: entry.isStreaming)
				: []
			return ChatTranscriptDocument.fragment(
				entry.message,
				blocks: blocks,
				tools: entry.tools,
				isStreaming: entry.isStreaming
			)
		}

		/// Messages joined by a line break that belongs to the message above. A message with no
		/// text yet, as a reply that hasn't started, adds nothing.
		internal static func joined(_ texts: [NSAttributedString]) -> NSAttributedString {
			let output: NSMutableAttributedString = .init()
			for text in texts where text.length > 0 {
				if output.length > 0 {
					let attributes: [NSAttributedString.Key: Any] = ChatTranscriptDocument.lineBreak(
						output.attributes(at: output.length - 1, effectiveRange: nil)
					)
					output.append(NSAttributedString(string: "\n", attributes: attributes))
				}
				output.append(text)
			}
			return output
		}
	}
}

/// The transcript's text view: selectable, never editable, drawing no background, and copying
/// what it draws as plain text without the room it keeps for SwiftUI's views or its icons.
internal final class ChatTranscriptNSTextView: NSTextView {
	internal init() {
		// TextKit 1, for tables (`NSTextTable`).
		let storage: NSTextStorage = .init()
		let layoutManager: NSLayoutManager = .init()
		let container: NSTextContainer = .init(size: .init(width: 0, height: CGFloat.greatestFiniteMagnitude))
		container.lineFragmentPadding = 0
		container.widthTracksTextView = false
		container.heightTracksTextView = false
		layoutManager.addTextContainer(container)
		storage.addLayoutManager(layoutManager)
		super.init(frame: .zero, textContainer: container)
		isEditable = false
		isSelectable = true
		isRichText = true
		importsGraphics = false
		allowsUndo = false
		drawsBackground = false
		usesFontPanel = false
		isAutomaticLinkDetectionEnabled = false
		isVerticallyResizable = false
		isHorizontallyResizable = false
		textContainerInset = .zero
		focusRingType = .none
		linkTextAttributes = [
			.foregroundColor: NSColor.controlAccentColor,
			.cursor: NSCursor.pointingHand,
		]
		setAccessibilityLabel(String.localized(.appUI.chat.panel))
	}

	override internal init(
		frame frameRect: NSRect,
		textContainer container: NSTextContainer?
	) {
		super.init(frame: frameRect, textContainer: container)
	}

	internal required init?(coder: NSCoder) {
		fatalError("init(coder:) is not supported")
	}

	override internal var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
		[.string]
	}

	override internal func writeSelection(
		to pboard: NSPasteboard,
		types: [NSPasteboard.PasteboardType]
	) -> Bool {
		guard let storage = textStorage
		else { return false }

		let text: String = selectedRanges
			.map(\.rangeValue)
			.filter { $0.length > 0 }
			.map { Self.copied(storage, range: $0) }
			.joined(separator: "\n")
		guard !text.isEmpty
		else { return false }

		pboard.clearContents()
		return pboard.setString(text, forType: .string)
	}

	/// The text in `range` as copied: what's drawn, without what's omitted, with line
	/// separators as line breaks and a table row's cells joined by tabs.
	internal static func copied(
		_ text: NSAttributedString,
		range: NSRange
	) -> String {
		var output: String = ""
		let source: NSString = text.string as NSString
		text.enumerateAttributes(in: range) { attributes, run, _ in
			guard attributes[ChatTranscriptKey.omitted] == nil
			else { return }

			if let replacement = attributes[ChatTranscriptKey.copiedAs] as? String {
				output += source.substring(with: run).replacingOccurrences(of: "\n", with: replacement)
			} else {
				output += source.substring(with: run)
			}
		}
		return output
			.replacingOccurrences(of: "\u{2028}", with: "\n")
			.replacingOccurrences(of: "\u{200B}", with: "")
			.replacingOccurrences(of: "\u{FFFC}", with: "")
	}
}
