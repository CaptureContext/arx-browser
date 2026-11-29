import AppKit
@testable import AppFeature
import AppUI
import BrowserCore
import Foundation
@testable import SettingsFeature
import SwiftUI
import Testing
import _ComposableArchitecture

/// Keys in a Settings field being edited (DEV-1419), in a real window kept off screen: a page's
/// ← handler runs before the field's editor and its focus state stays true meanwhile, so the
/// page asks AppKit whether text is being edited before going back.
@MainActor
@Suite(.renderTurn, .dependencies)
internal struct SettingsFieldKeysTests {
	@Test
	internal func leftArrowInAFieldMovesTheCaretAndKeepsThePage() throws {
		let (store, window, host) = makeWindow()
		defer { window.close() }

		let editor = try Self.editName(in: host, window: window)
		editor.setSelectedRange(.init(location: 3, length: 0))
		window.sendEvent(try Self.key(NSLeftArrowFunctionKey, code: 123, in: window))
		Self.settle(host)
		#expect(store.page == .appLinks)
		#expect(editor.selectedRange() == NSRange(location: 2, length: 0))
	}

	@Test
	internal func aFieldKeepsEveryKeySettingsHandles() throws {
		let (store, window, host) = makeWindow()
		defer { window.close() }

		let handlers = store.routingPreferences.appLinks.handlers
		let editor = try Self.editName(in: host, window: window)
		editor.setSelectedRange(.init(location: 3, length: 0))
		let keys: [(Int, UInt16)] = [
			(NSRightArrowFunctionKey, 124), (NSUpArrowFunctionKey, 126), (NSDownArrowFunctionKey, 125),
			(NSDeleteCharacter, 51), (NSDeleteFunctionKey, 117),
		]
		for (character, code) in keys {
			window.sendEvent(try Self.key(character, code: code, in: window))
			Self.settle(host)
			#expect(store.page == .appLinks)
			#expect(window.firstResponder === editor)
		}

		// → ↑ ↓ left the caret at the end; Delete took the last letter and Forward Delete nothing.
		#expect(editor.string == "Claud")

		// The handler itself is neither removed nor reordered, only renamed by what was typed.
		#expect(store.routingPreferences.appLinks.handlers.map(\.id) == handlers.map(\.id))
	}

	@Test
	internal func leftArrowOnThePageStillGoesBack() throws {
		let (store, window, host) = makeWindow()
		defer { window.close() }

		#expect(!(window.firstResponder is NSText))
		window.sendEvent(try Self.key(NSLeftArrowFunctionKey, code: 123, in: window))
		Self.settle(host)
		#expect(store.page == nil)
	}

	/// Puts the caret in the handler's Name field and returns its editor.
	private static func editName(
		in host: NSView,
		window: NSWindow
	) throws -> NSTextView {
		let field = try #require(
			views(in: host).lazy.compactMap { $0 as? NSTextField }.first { $0.isEditable && $0.stringValue == "Claude" }
		)
		#expect(window.makeFirstResponder(field))
		settle(host)
		return try #require(window.firstResponder as? NSTextView)
	}

	private func makeWindow() -> (StoreOf<SettingsFeature>, NSWindow, NSView) {
		var state = SettingsFeature.State()
		state.category = .links
		state.page = .appLinks
		state.$routingPreferences.withLock {
			$0 = .init()
			$0.appLinks.handlers = [.init(id: UUID(), name: "Claude", scheme: "claude")]
		}
		let store = Store(initialState: state) {
			SettingsFeature()
		} withDependencies: {
			$0.defaultBrowser = .unavailable
			$0.appLinks = .previewValue
		}
		let size = CGSize(width: SettingsWindowSize.width, height: SettingsWindowSize.height)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.titled, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let host = NSHostingView(
			rootView: SettingsView(
				store: store,
				organization: IntegrationFeatureTests().fixture(),
				shortcuts: []
			)
		)
		host.frame = .init(origin: .zero, size: size)
		window.contentView = host
		Self.settle(host)
		return (store, window, host)
	}

	private static func key(
		_ character: Int,
		code: UInt16,
		in window: NSWindow
	) throws -> NSEvent {
		let characters = String(Character(try #require(UnicodeScalar(character))))
		return try #require(NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: character >= 0xF700 ? [.function, .numericPad] : [],
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: code
		))
	}

	private static func settle(_ host: NSView) {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
	}

	private static func views(in view: NSView) -> [NSView] {
		[view] + view.subviews.flatMap { views(in: $0) }
	}
}
