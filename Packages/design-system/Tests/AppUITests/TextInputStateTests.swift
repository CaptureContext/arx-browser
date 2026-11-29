import AppKit
import AppUI
import Testing

/// What `onKeyPress(_:unless:)` asks AppKit before a handler takes a key (DEV-1419).
@MainActor
@Suite
internal struct TextInputStateTests {
	@Test
	internal func aFieldBeingEditedHasTheKeys() throws {
		let (window, field) = Self.window()
		defer { window.close() }

		#expect(!TextInputState.editingText.holds(in: window))
		#expect(window.makeFirstResponder(field))
		#expect(TextInputState.editingText.holds(in: window))
		#expect(!TextInputState.composingText.holds(in: window))
	}

	@Test
	internal func markedTextIsComposing() throws {
		let (window, field) = Self.window()
		defer { window.close() }

		#expect(window.makeFirstResponder(field))
		let editor = try #require(window.firstResponder as? NSTextView)
		editor.setMarkedText("にほん", selectedRange: .init(location: 3, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
		#expect(TextInputState.composingText.holds(in: window))
		#expect(TextInputState.editingText.holds(in: window))

		editor.unmarkText()
		#expect(!TextInputState.composingText.holds(in: window))
	}

	@Test
	internal func aControlOrNoWindowHasNeither() {
		let (window, _) = Self.window()
		defer { window.close() }

		let button = NSButton(title: "Open", target: nil, action: nil)
		button.refusesFirstResponder = false
		window.contentView?.addSubview(button)
		window.makeFirstResponder(button)
		#expect(!TextInputState.editingText.holds(in: window))
		#expect(!TextInputState.composingText.holds(in: window))
		#expect(!TextInputState.editingText.holds(in: nil))
	}

	private static func window() -> (NSWindow, NSTextField) {
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 300, height: 100),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let field = NSTextField(string: "Claude")
		field.frame = .init(x: 10, y: 10, width: 200, height: 24)
		window.contentView?.addSubview(field)
		return (window, field)
	}
}
