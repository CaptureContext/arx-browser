#if APPLE_PASSWORDS_EXPERIMENT
@testable import AppFeature
import AppKit
import BrowserCore
import BrowserEngineClient
import Testing

/// Arx's key at a field iCloud Passwords owns (DEV-1487, Figma frames 8–10): beside the field where
/// the page has room at its trailing side, otherwise inside it before the extension's key; the
/// list it opens stays below the field.
@MainActor
@Suite
internal struct AutofillKeyButtonTests {
	private let page = CGSize(width: 800, height: 600)

	@Test
	internal func theKeySitsBesideTheFieldWhereThereIsRoom() {
		let field = CGRect(x: 100, y: 200, width: 300, height: 48)
		let key = AutofillKeyButton.frame(field: field, isRightToLeft: false, in: page)
		#expect(key == CGRect(x: 406, y: 210, width: 28, height: 28))
		// Right to left: on the field's leading edge, which is its trailing side there.
		let rtl = AutofillKeyButton.frame(field: field, isRightToLeft: true, in: page)
		#expect(rtl == CGRect(x: 66, y: 210, width: 28, height: 28))
	}

	@Test
	internal func theKeyGoesInsideTheFieldBeforeTheExtensionsKeyWithoutRoom() {
		let field = CGRect(x: 0, y: 200, width: 790, height: 48)
		let key = AutofillKeyButton.frame(field: field, isRightToLeft: false, in: page)
		// Its trailing edge 32 pt from the field's: the extension's key takes the last 26.
		#expect(key == CGRect(x: 734, y: 212, width: 24, height: 24))
		#expect(key.maxX <= field.maxX - 6 - 20)
		let rtl = AutofillKeyButton.frame(field: CGRect(x: 10, y: 200, width: 790, height: 48), isRightToLeft: true, in: page)
		#expect(rtl == CGRect(x: 42, y: 212, width: 24, height: 24))
	}

	@Test
	internal func theKeysListNeverFlipsAbove() throws {
		let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
		let view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
		window.contentView = view
		let screen = try #require(window.screen ?? NSScreen.main)
		// The field sits at the very bottom of a window at the bottom of the screen: no room below.
		window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY))
		var suggestions = BrowserAutofillSuggestions(
			tabID: .init(rawValue: UUID()),
			session: 1,
			field: CGRect(x: 20, y: 540, width: 300, height: 48),
			isRightToLeft: false,
			selected: nil,
			items: [.init(id: 1, kind: .password, title: "kim@example.com")]
		)
		let flipped = try #require(AutofillDropdown.frame(for: suggestions, in: view, window: window))
		let field = window.convertToScreen(view.convert(NSRect(x: 20, y: 12, width: 300, height: 48), to: nil))
		#expect(flipped.minY >= field.maxY)

		suggestions.staysBelow = true
		let below = try #require(AutofillDropdown.frame(for: suggestions, in: view, window: window))
		#expect(below.maxY <= field.minY)
	}
}
#endif
