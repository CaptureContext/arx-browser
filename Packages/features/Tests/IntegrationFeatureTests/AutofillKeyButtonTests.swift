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

	/// The engine's "hidden" right after a press is the press's own blur (Max's log: the key went
	/// with "endEditing" as it was clicked): the key stays. Later, or with no press, it goes.
	@Test
	internal func aHideRightAfterAPressKeepsTheKey() {
		let pressed: ContinuousClock.Instant = .now
		#expect(AutofillKeyButton.keepsKey(hiddenAt: pressed.advanced(by: .milliseconds(100)), pressedAt: pressed))
		#expect(!AutofillKeyButton.keepsKey(hiddenAt: pressed.advanced(by: .seconds(2)), pressedAt: pressed))
		#expect(!AutofillKeyButton.keepsKey(hiddenAt: pressed.advanced(by: .milliseconds(100)), pressedAt: nil))
		// A hide from before the press isn't the press's.
		#expect(!AutofillKeyButton.keepsKey(hiddenAt: pressed.advanced(by: .milliseconds(-50)), pressedAt: pressed))
	}

	/// The key acts as the button goes down and takes an inactive window's first click, without
	/// becoming first responder or ordering its window, so the page keeps its field.
	@Test
	internal func theKeyActsOnMouseDownWithoutTakingFocus() throws {
		var pressed = 0
		let control = AutofillKeyControl(content: NSView())
		control.press = { pressed += 1 }
		#expect(control.acceptsFirstMouse(for: nil))
		#expect(!control.acceptsFirstResponder)
		let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
		#expect(control.shouldDelayWindowOrdering(for: down))
		control.mouseDown(with: down)
		#expect(pressed == 1)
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
