import AgentClient
import AppKit
import AppUI
import Foundation
import SwiftUI

/// The transcript's text as one document (DEV-1460): every message, the browser's work and each
/// answer's Markdown in one attributed string, which one text view lays out and selects, so a
/// selection runs across messages and blocks as in a document.
///
/// Before, each message and each Markdown block was its own SwiftUI `Text` with
/// `.textSelection(.enabled)`. SwiftUI makes every such `Text` a separate selectable region, and a
/// selection can't leave it: a drag stopped at the edge of a paragraph, a list item or a message,
/// starting a new one cleared the last, and the tool chip, list markers and code headers weren't
/// selectable at all.
///
/// The text carries marks (``ChatTranscriptKey``) for what SwiftUI draws around it: the person's
/// card, a tool chip, a code block's ground and its copy button, quote bars, rules, a message's
/// attachments and an answer's copy button. ``ChatTranscriptLayout`` turns them into rects once the
/// text is laid out.
internal enum ChatTranscriptDocument {
	/// One message's text, ending without a line break: the view joins messages with one.
	internal static func fragment(
		_ message: AgentMessage,
		blocks: [ChatMarkdown.Block],
		tools: ChatTranscriptTools?,
		isStreaming: Bool
	) -> NSAttributedString {
		var writer: Writer = .init(messageID: message.id)
		switch message.role {
		case .user:
			writer.user(message)

		case .assistant:
			writer.assistant(message, blocks: blocks, tools: tools, isStreaming: isStreaming)
		}
		return writer.finish()
	}

	/// A line break's attributes, from the text before it: its paragraph and marks, but no
	/// inline fill, link or line, which would run on to the line's end.
	internal static func lineBreak(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
		var attributes: [NSAttributedString.Key: Any] = attributes
		for key in [NSAttributedString.Key.backgroundColor, .link, .strikethroughStyle, .underlineStyle, .attachment] {
			attributes[key] = nil
		}
		return attributes
	}
}

/// The chip over an answer that names the browser tools it used.
internal struct ChatTranscriptTools: Equatable {
	internal var summary: String
	internal var isFailed: Bool

	internal init(
		summary: String,
		isFailed: Bool
	) {
		self.summary = summary
		self.isFailed = isFailed
	}

	internal init?(
		_ tools: [AgentToolActivity],
		turn: ChatTurn?
	) {
		guard let summary = ChatStudioTools.summary(tools, turn: turn)
		else { return nil }

		let isRunning: Bool = tools.contains { ChatToolStatus($0, turn: turn) == .running }
		self.summary = summary
		self.isFailed = !isRunning && tools.contains { ChatToolStatus($0, turn: turn) == .failed }
	}
}

// MARK: - Marks

/// The attributes the transcript's text carries for the view.
internal enum ChatTranscriptKey {
	/// A ``ChatTranscriptBlock``: something drawn around this text.
	internal static let block: NSAttributedString.Key = .init("arx.chat.block")

	/// The message the text belongs to, its ID's string.
	internal static let message: NSAttributedString.Key = .init("arx.chat.message")

	/// An answer's text, with its message ID's string: hovering it shows its copy button.
	internal static let answer: NSAttributedString.Key = .init("arx.chat.answer")

	/// A quote's bar, at this x (an `NSNumber`).
	internal static let quote: NSAttributedString.Key = .init("arx.chat.quote")

	/// Text that's drawn but never copied: icons, a code block's language, room kept for a view.
	internal static let omitted: NSAttributedString.Key = .init("arx.chat.omitted")

	/// What a copied line break becomes, as a tab between a table row's cells.
	internal static let copiedAs: NSAttributedString.Key = .init("arx.chat.copiedAs")
}

/// Something SwiftUI draws around a range of the transcript's text.
internal final class ChatTranscriptBlock: NSObject {
	internal enum Kind: Equatable {
		/// The person's message, on a raised card at the trailing side.
		case card

		/// Room under the person's message for its attachment chips.
		case attachments

		/// The chip naming the browser's work.
		case tools(isFailed: Bool)

		/// A code block's ground, with its copy button: `text` is the code.
		case code(text: String)

		/// Room under an answer for its copy button.
		case copyAnswer

		/// A rule's line.
		case rule
	}

	/// Unique in the transcript, so neighbouring blocks never merge.
	internal let id: String
	internal let kind: Kind
	internal let messageID: UUID

	/// Where the block starts from the text's leading edge: its list's or quote's indent.
	internal let leading: CGFloat

	internal init(
		id: String,
		kind: Kind,
		messageID: UUID,
		leading: CGFloat
	) {
		self.id = id
		self.kind = kind
		self.messageID = messageID
		self.leading = leading
	}

	override internal func isEqual(_ object: Any?) -> Bool {
		(object as? ChatTranscriptBlock)?.id == id
	}

	override internal var hash: Int {
		id.hashValue
	}
}

// MARK: - Metrics

/// The transcript's sizes, as the SwiftUI transcript had them.
internal enum ChatTranscriptMetrics {
	internal static let answerSize: CGFloat = 13.5
	internal static let userSize: CGFloat = 13

	/// Between messages.
	internal static let messageSpacing: CGFloat = 14

	/// Above the person's message, on top of ``messageSpacing``.
	internal static let userTopSpacing: CGFloat = 6

	/// The person's card: its text's inset and how far it keeps from the leading edge.
	internal static let cardPadding: CGSize = .init(width: 12, height: 9)
	internal static let cardLeadingMargin: CGFloat = 36

	/// An answer's inset on both sides.
	internal static let answerInset: CGFloat = 2

	/// The tool chip's text inset.
	internal static let chipPadding: CGSize = .init(width: 9, height: 5)

	/// Between an answer's parts: the chip, the text, the copy button.
	internal static let answerSpacing: CGFloat = 8

	/// A code block's insets: its language row's top, its text's sides and bottom.
	internal static let codeTop: CGFloat = 4
	internal static let codeInset: CGFloat = 10
	internal static let codeBottom: CGFloat = 9

	/// The copy button's room: the language row keeps clear of it.
	internal static let codeButton: CGFloat = 22

	/// Room for the attachment chips and the copy button.
	internal static let attachmentsHeight: CGFloat = 24
	internal static let copyAnswerHeight: CGFloat = 16

	/// The leading x of the person's card text in a transcript `width` wide, for text that
	/// measures `textWidth`: the card hugs its text at the trailing side.
	internal static func cardIndent(
		width: CGFloat,
		textWidth: CGFloat
	) -> CGFloat {
		let maxText: CGFloat = max(0, width - cardLeadingMargin - cardPadding.width * 2)
		let text: CGFloat = min(textWidth.rounded(.up) + 1, maxText)
		return max(cardLeadingMargin + cardPadding.width, width - cardPadding.width - text)
	}
}

// MARK: - Colors

extension NSColor {
	/// A SwiftUI color as an AppKit one that follows the appearance it's drawn in, so asset
	/// colors keep their dark variants in the text view.
	internal static func chatDynamic(_ color: Color) -> NSColor {
		NSColor(name: nil) { appearance in
			var environment: EnvironmentValues = .init()
			environment.colorScheme = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
			return NSColor(cgColor: color.resolve(in: environment).cgColor) ?? .labelColor
		}
	}
}

private enum ChatTranscriptColors {
	static var text: NSColor { .chatDynamic(BrowserTheme.text) }
	static var secondary: NSColor { .chatDynamic(BrowserTheme.secondary) }
	static var fill: NSColor { .chatDynamic(BrowserTheme.fill) }
	static var line: NSColor { .chatDynamic(BrowserTheme.divider.opacity(BrowserMetrics.Section.dividerOpacity)) }
	static var accent: NSColor { .controlAccentColor }
	static var failed: NSColor { .systemOrange }
}

// MARK: - Writing

/// Writes a message's paragraphs. Each paragraph's spacing before it holds the gap from the one
/// above; the last one's spacing after holds what's left, such as the card's bottom inset.
private struct Writer {
	let messageID: UUID
	var output: NSMutableAttributedString = .init()
	var pendingSpacing: CGFloat = 0
	var blockCount: Int = 0

	/// Set after a table cell that isn't its row's last: the next break copies as a tab.
	var pendingCellSeparator: Bool = false

	init(messageID: UUID) {
		self.messageID = messageID
	}

	mutating func space(_ points: CGFloat) {
		pendingSpacing += points
	}

	mutating func nextBlockID(_ prefix: String) -> String {
		blockCount += 1
		return "\(prefix)-\(messageID.uuidString)-\(blockCount)"
	}

	/// Appends a paragraph, its spacing before it taken from what's pending.
	mutating func paragraph(
		_ text: NSAttributedString,
		style: NSMutableParagraphStyle
	) {
		style.paragraphSpacingBefore = pendingSpacing
		pendingSpacing = 0
		if output.length > 0 {
			// The line break belongs to the paragraph above, with its attributes.
			var attributes: [NSAttributedString.Key: Any] = ChatTranscriptDocument.lineBreak(
				output.attributes(at: output.length - 1, effectiveRange: nil)
			)
			attributes[ChatTranscriptKey.copiedAs] = pendingCellSeparator ? "\t" : nil
			output.append(NSAttributedString(string: "\n", attributes: attributes))
		}
		pendingCellSeparator = false
		let start: Int = output.length
		output.append(text)
		output.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: text.length))
	}

	/// A line of `height` points that only keeps room for a view drawn over it.
	mutating func room(
		_ block: ChatTranscriptBlock,
		height: CGFloat,
		alignment: NSTextAlignment = .natural
	) {
		let style: NSMutableParagraphStyle = .init()
		style.minimumLineHeight = height
		style.maximumLineHeight = height
		style.alignment = alignment
		paragraph(
			NSAttributedString(string: "\u{200B}", attributes: [
				.font: NSFont.systemFont(ofSize: 1),
				ChatTranscriptKey.block: block,
				ChatTranscriptKey.omitted: true,
			]),
			style: style
		)
	}

	mutating func finish() -> NSAttributedString {
		if pendingSpacing > 0, output.length > 0 {
			let range: NSRange = (output.string as NSString).paragraphRange(for: NSRange(location: output.length - 1, length: 0))
			if let style = (output.attribute(.paragraphStyle, at: output.length - 1, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
				style.paragraphSpacing = pendingSpacing
				output.addAttribute(.paragraphStyle, value: style, range: range)
			}
		}
		if output.length > 0 {
			output.addAttribute(ChatTranscriptKey.message, value: messageID.uuidString, range: NSRange(location: 0, length: output.length))
		}
		return output
	}

	// MARK: Messages

	mutating func user(_ message: AgentMessage) {
		space(ChatTranscriptMetrics.messageSpacing + ChatTranscriptMetrics.userTopSpacing + ChatTranscriptMetrics.cardPadding.height)
		let text: String = message.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\u{2028}")
		let card: ChatTranscriptBlock = .init(id: nextBlockID("card"), kind: .card, messageID: messageID, leading: 0)
		let style: NSMutableParagraphStyle = .init()

		// Until the view measures it at its width.
		style.firstLineHeadIndent = ChatTranscriptMetrics.cardLeadingMargin + ChatTranscriptMetrics.cardPadding.width
		style.headIndent = style.firstLineHeadIndent
		style.tailIndent = -ChatTranscriptMetrics.cardPadding.width
		paragraph(
			NSAttributedString(string: text.isEmpty ? "\u{200B}" : text, attributes: [
				.font: NSFont.systemFont(ofSize: ChatTranscriptMetrics.userSize),
				.foregroundColor: ChatTranscriptColors.text,
				ChatTranscriptKey.block: card,
			]),
			style: style
		)
		space(ChatTranscriptMetrics.cardPadding.height)
		if !message.attachments.isEmpty {
			space(6)
			room(
				.init(id: nextBlockID("attachments"), kind: .attachments, messageID: messageID, leading: 0),
				height: ChatTranscriptMetrics.attachmentsHeight
			)
		}
	}

	mutating func assistant(
		_ message: AgentMessage,
		blocks: [ChatMarkdown.Block],
		tools: ChatTranscriptTools?,
		isStreaming: Bool
	) {
		space(ChatTranscriptMetrics.messageSpacing)
		let start: Int = output.length
		var hasPart: Bool = false
		if let tools {
			self.tools(tools)
			space(ChatTranscriptMetrics.answerSpacing + ChatTranscriptMetrics.chipPadding.height)
			hasPart = true
		}
		if !blocks.isEmpty {
			let style: ChatMarkdownStyle = .init(size: ChatTranscriptMetrics.answerSize, design: .default)
			markdown(blocks, style: style, context: .init(indent: ChatTranscriptMetrics.answerInset))
			hasPart = true
		}
		if !isStreaming, !message.text.isEmpty {
			space(ChatTranscriptMetrics.answerSpacing)
			room(
				.init(
					id: nextBlockID("copy"),
					kind: .copyAnswer,
					messageID: messageID,
					leading: ChatTranscriptMetrics.answerInset
				),
				height: ChatTranscriptMetrics.copyAnswerHeight
			)
		}
		if hasPart || output.length > start {
			output.addAttribute(
				ChatTranscriptKey.answer,
				value: messageID.uuidString,
				range: NSRange(location: start, length: output.length - start)
			)
		}
	}

	mutating func tools(_ tools: ChatTranscriptTools) {
		let color: NSColor = tools.isFailed ? ChatTranscriptColors.failed : ChatTranscriptColors.accent
		let font: NSFont = .systemFont(ofSize: 11.5, weight: .medium)
		let chip: ChatTranscriptBlock = .init(
			id: nextBlockID("tools"),
			kind: .tools(isFailed: tools.isFailed),
			messageID: messageID,
			leading: ChatTranscriptMetrics.answerInset
		)
		let text: NSMutableAttributedString = .init()
		let symbol: String = tools.isFailed ? "exclamationmark.circle" : "globe"
		if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
			.withSymbolConfiguration(.init(pointSize: 11, weight: .regular).applying(.init(paletteColors: [color])))
		{
			let attachment: NSTextAttachment = .init()
			attachment.image = image
			attachment.bounds = CGRect(x: 0, y: -2, width: image.size.width, height: image.size.height)
			let icon: NSMutableAttributedString = .init(attachment: attachment)
			icon.append(NSAttributedString(string: " "))
			icon.addAttribute(ChatTranscriptKey.omitted, value: true, range: NSRange(location: 0, length: icon.length))
			text.append(icon)
		}
		text.append(NSAttributedString(string: tools.summary))
		text.addAttributes(
			[.font: font, .foregroundColor: color, ChatTranscriptKey.block: chip],
			range: NSRange(location: 0, length: text.length)
		)
		let style: NSMutableParagraphStyle = .init()
		style.firstLineHeadIndent = ChatTranscriptMetrics.answerInset + ChatTranscriptMetrics.chipPadding.width
		style.headIndent = style.firstLineHeadIndent
		style.tailIndent = -(ChatTranscriptMetrics.answerInset + ChatTranscriptMetrics.chipPadding.width)
		space(ChatTranscriptMetrics.chipPadding.height)
		paragraph(text, style: style)
	}

	// MARK: Markdown

	struct Context {
		var indent: CGFloat
		var listDepth: Int = 0
		var color: NSColor = ChatTranscriptColors.text
		var quoteBars: [CGFloat] = []
	}

	mutating func markdown(
		_ blocks: [ChatMarkdown.Block],
		style: ChatMarkdownStyle,
		context: Context
	) {
		for (index, block) in blocks.enumerated() {
			if index > 0 {
				space(style.blockSpacing)
			}
			self.block(block, style: style, context: context)
		}
	}

	mutating func block(
		_ block: ChatMarkdown.Block,
		style: ChatMarkdownStyle,
		context: Context
	) {
		switch block {
		case let .paragraph(text):
			let body: NSFont = .systemFont(ofSize: style.size)
			paragraph(inline(text, font: body, style: style, context: context), style: indented(context))

		case let .heading(level, text):
			if level <= 2 {
				space(style.size * 0.2)
			}
			let font: NSFont = .systemFont(ofSize: style.headingSize(level), weight: .semibold)
			paragraph(inline(text, font: font, style: style, context: context), style: indented(context))

		case let .list(list):
			self.list(list, style: style, context: context)

		case let .quote(blocks):
			var nested: Context = context
			nested.quoteBars.append(context.indent)
			nested.indent += 10
			nested.color = ChatTranscriptColors.secondary
			markdown(blocks, style: style, context: nested)

		case let .code(language, text):
			code(language: language, text: text, style: style, context: context)

		case let .table(table):
			self.table(table, style: style, context: context)

		case .rule:
			space(style.size * 0.2)
			room(
				.init(id: nextBlockID("rule"), kind: .rule, messageID: messageID, leading: context.indent),
				height: 1
			)
			space(style.size * 0.2)
		}
	}

	func indented(
		_ context: Context,
		first: CGFloat? = nil
	) -> NSMutableParagraphStyle {
		let style: NSMutableParagraphStyle = .init()
		style.firstLineHeadIndent = first ?? context.indent
		style.headIndent = context.indent
		style.tailIndent = -ChatTranscriptMetrics.answerInset
		return style
	}

	/// Inline text as drawn: emphasis, code in the monospaced face on a subtle fill,
	/// strikethrough, and web links; other links stay text.
	func inline(
		_ text: AttributedString,
		font: NSFont,
		style: ChatMarkdownStyle,
		context: Context
	) -> NSAttributedString {
		let output: NSMutableAttributedString = .init()
		for run in text.runs {
			var runFont: NSFont = font
			var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: context.color]
			if let intent = run.inlinePresentationIntent {
				if intent.contains(.code) {
					runFont = .monospacedSystemFont(ofSize: style.codeSize, weight: .regular)
					attributes[.backgroundColor] = ChatTranscriptColors.fill
				}
				var traits: NSFontDescriptor.SymbolicTraits = []
				if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
				if intent.contains(.emphasized) { traits.insert(.italic) }
				if !traits.isEmpty {
					runFont = NSFont(
						descriptor: runFont.fontDescriptor.withSymbolicTraits(runFont.fontDescriptor.symbolicTraits.union(traits)),
						size: runFont.pointSize
					) ?? runFont
				}
				if intent.contains(.strikethrough) {
					attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
				}
			}
			if let link = run.link, ["http", "https"].contains(link.scheme?.lowercased() ?? "") {
				attributes[.link] = link
			}
			attributes[.font] = runFont
			output.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
		}
		if !context.quoteBars.isEmpty {
			output.addAttribute(
				ChatTranscriptKey.quote,
				value: context.quoteBars.last ?? 0,
				range: NSRange(location: 0, length: output.length)
			)
		}
		return output
	}

	mutating func list(
		_ list: ChatMarkdown.List,
		style: ChatMarkdownStyle,
		context: Context
	) {
		let font: NSFont = .systemFont(ofSize: style.size)
		let bullets: [String] = ["•", "◦", "▪︎"]
		let markers: [String] = list.items.map { item in
			if let isChecked = item.isChecked { return isChecked ? "☑︎" : "☐" }
			if list.isOrdered { return "\(item.ordinal)." }
			return bullets[context.listDepth % bullets.count]
		}

		// The widest marker keeps every item's text on one edge.
		let markerWidth: CGFloat = markers
			.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
			.max() ?? 0
		let textIndent: CGFloat = context.indent + markerWidth.rounded(.up) + 6
		var nested: Context = context
		nested.indent = textIndent
		nested.listDepth += 1

		for (index, item) in list.items.enumerated() {
			if index > 0 {
				space(style.size * 0.35)
			}
			let marker: NSAttributedString = .init(string: markers[index] + "\t", attributes: [
				.font: font,
				.foregroundColor: item.isChecked == true ? ChatTranscriptColors.accent : ChatTranscriptColors.secondary,
			])
			let paragraphStyle: NSMutableParagraphStyle = indented(nested, first: context.indent)
			paragraphStyle.tabStops = [NSTextTab(textAlignment: .natural, location: textIndent)]
			paragraphStyle.defaultTabInterval = 0

			var rest: ArraySlice<ChatMarkdown.Block> = item.blocks[...]
			let line: NSMutableAttributedString = .init(attributedString: marker)
			if case let .paragraph(text)? = rest.first {
				line.append(inline(text, font: font, style: style, context: nested))
				rest = rest.dropFirst()
			}
			paragraph(line, style: paragraphStyle)
			for block in rest {
				space(style.blockSpacing)
				self.block(block, style: style, context: nested)
			}
		}
	}

	mutating func code(
		language: String?,
		text: String,
		style: ChatMarkdownStyle,
		context: Context
	) {
		let block: ChatTranscriptBlock = .init(
			id: nextBlockID("code"),
			kind: .code(text: text),
			messageID: messageID,
			leading: context.indent
		)
		let inset: CGFloat = context.indent + ChatTranscriptMetrics.codeInset

		// The language row: drawn, not copied, clear of the copy button.
		let header: NSMutableParagraphStyle = indented(context)
		header.firstLineHeadIndent = inset
		header.headIndent = inset
		header.tailIndent = -(ChatTranscriptMetrics.answerInset + ChatTranscriptMetrics.codeButton)
		header.minimumLineHeight = 18
		space(ChatTranscriptMetrics.codeTop)
		paragraph(
			NSAttributedString(string: language.map { $0.isEmpty ? "\u{200B}" : $0 } ?? "\u{200B}", attributes: [
				.font: NSFont.systemFont(ofSize: style.size - 2.5, weight: .medium),
				.foregroundColor: ChatTranscriptColors.secondary,
				ChatTranscriptKey.block: block,
				ChatTranscriptKey.omitted: true,
			]),
			style: header
		)

		// The code wraps rather than running past the panel's edge.
		let body: NSMutableParagraphStyle = indented(context)
		body.firstLineHeadIndent = inset
		body.headIndent = inset
		body.tailIndent = -(ChatTranscriptMetrics.answerInset + ChatTranscriptMetrics.codeInset)
		space(2)
		let code: String = text.hasSuffix("\n") ? String(text.dropLast()) : text
		paragraph(
			NSAttributedString(string: code.isEmpty ? "\u{200B}" : code.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: [
				.font: NSFont.monospacedSystemFont(ofSize: style.codeSize, weight: .regular),
				.foregroundColor: context.color,
				ChatTranscriptKey.block: block,
			]),
			style: body
		)
		space(ChatTranscriptMetrics.codeBottom)
	}

	mutating func table(
		_ table: ChatMarkdown.Table,
		style: ChatMarkdownStyle,
		context: Context
	) {
		let columns: Int = table.alignments.count
		guard columns > 0
		else { return }

		let textTable: NSTextTable = .init()
		textTable.numberOfColumns = columns
		textTable.collapsesBorders = true
		textTable.hidesEmptyCells = false
		textTable.setWidth(context.indent, type: .absoluteValueType, for: .margin, edge: .minX)

		// The gap above is the table's, not its first cell's.
		textTable.setWidth(pendingSpacing, type: .absoluteValueType, for: .margin, edge: .minY)
		pendingSpacing = 0

		let rows: [[AttributedString]] = [table.header] + table.rows
		let body: NSFont = .systemFont(ofSize: style.size)
		let header: NSFont = .systemFont(ofSize: style.size, weight: .semibold)
		for (row, cells) in rows.enumerated() {
			for column in 0..<columns {
				let cell: NSTextTableBlock = .init(
					table: textTable,
					startingRow: row,
					rowSpan: 1,
					startingColumn: column,
					columnSpan: 1
				)
				cell.setWidth(0.5, type: .absoluteValueType, for: .border)
				cell.setBorderColor(ChatTranscriptColors.line)
				cell.setWidth(8, type: .absoluteValueType, for: .padding, edge: .minX)
				cell.setWidth(8, type: .absoluteValueType, for: .padding, edge: .maxX)
				cell.setWidth(5, type: .absoluteValueType, for: .padding, edge: .minY)
				cell.setWidth(5, type: .absoluteValueType, for: .padding, edge: .maxY)
				cell.setValue(style.cellWidth, type: .absoluteValueType, for: .maximumWidth)
				if row == 0 {
					cell.backgroundColor = ChatTranscriptColors.fill
				}
				let paragraphStyle: NSMutableParagraphStyle = .init()
				paragraphStyle.textBlocks = [cell]
				paragraphStyle.alignment = switch table.alignments[column] {
				case .leading: .natural
				case .center: .center
				case .trailing: .right
				}
				let text: AttributedString = column < cells.count ? cells[column] : .init()
				let line: NSMutableAttributedString = .init(attributedString: inline(
					text,
					font: row == 0 ? header : body,
					style: style,
					context: context
				))
				if line.length == 0 {
					line.append(NSAttributedString(string: "\u{200B}", attributes: [.font: body]))
				}
				paragraph(line, style: paragraphStyle)
				if column < columns - 1 {
					// The break after a cell copies as a tab, so a copied row stays one line.
					pendingCellSeparator = true
				}
			}
		}
	}

}
