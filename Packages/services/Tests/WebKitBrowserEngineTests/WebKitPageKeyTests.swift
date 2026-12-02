import AppKit
import BrowserCore
import Foundation
import ObjectiveC
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// The key beep (#5): a key a page leaves unhandled goes back up AppKit's responder chain, where
/// nothing takes it and AppKit beeps. A player that toggles on `keyup`, as Netflix's does, leaves
/// Space's `keydown`. The page's own view keeps a typed key it left; other keys go on.
@Suite(.serialized)
@MainActor
internal struct WebKitPageKeyTests {
	/// A page that can't scroll, with a player that toggles on Space's `keyup` and handles the
	/// arrows on `keydown`, both with `preventDefault` only there.
	private static let player: String = """
	<html><head><title>Player</title></head>
	<body style="margin: 0; overflow: hidden; height: 100vh">
	<div id=player tabindex=0 style="width: 100%; height: 100%">Player</div>
	<script>
	window.downs = 0; window.toggles = 0; window.seeks = 0;
	addEventListener('keydown', (event) => {
		window.downs += 1;
		if (event.key.startsWith('Arrow')) { event.preventDefault(); window.seeks += 1; }
	});
	addEventListener('keyup', (event) => {
		if (event.key === ' ') { event.preventDefault(); window.toggles += 1; }
	});
	document.getElementById('player').focus();
	</script>
	</body></html>
	"""

	/// What reaches the views behind the page: the responder chain AppKit beeps at the end of.
	private final class ChainRecorder: NSView {
		var keys: [UInt16] = []

		override func keyDown(with event: NSEvent) {
			keys.append(event.keyCode)
		}
	}

	/// WebKit hands a `keydown` the page left back to `NSApp.sendEvent`, which gives a key event to
	/// the key window. The test's window is never shown, so never key: while a test runs, the app
	/// gives such an event to its own window instead, as it would to a key window.
	private final class KeyWindowlessApplication: NSApplication {
		override func sendEvent(_ event: NSEvent) {
			guard
				event.type == .keyDown || event.type == .keyUp,
				keyWindow == nil,
				let window = window(withWindowNumber: event.windowNumber)
			else { return super.sendEvent(event) }

			window.sendEvent(event)
		}
	}

	private static func routingKeysToTheirWindow<T>(_ body: () async throws -> T) async rethrows -> T {
		let application = NSApplication.shared
		let original: AnyClass = object_getClass(application)!
		object_setClass(application, KeyWindowlessApplication.self)
		defer { object_setClass(application, original) }
		return try await body()
	}

	private struct Fixture {
		var page: WebKitPage
		var window: NSWindow
		var recorder: ChainRecorder
		var server: LoopbackPageServer
	}

	private func fixture() async throws -> Fixture {
		let server = try LoopbackPageServer(pages: ["/": Self.player])
		let base = try await server.start()
		let page = WebKitPage(
			tabID: .init(rawValue: UUID()),
			profileID: .init(rawValue: UUID()),
			isPrivate: false,
			dataStore: .nonPersistent(),
			swipes: false
		)
		// Never ordered in: the window only gives the page a responder chain and a first responder.
		let window = NSWindow(
			contentRect: .init(x: -10_000, y: -10_000, width: 640, height: 400),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		let recorder = ChainRecorder(frame: .init(x: 0, y: 0, width: 640, height: 400))
		window.contentView = recorder
		page.webView.frame = recorder.bounds
		recorder.addSubview(page.webView)
		window.makeFirstResponder(page.webView)

		page.load(base)
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.url == nil {
			try await Task.sleep(for: .milliseconds(20))
		}
		return .init(page: page, window: window, recorder: recorder, server: server)
	}

	private func number(_ expression: String, on page: WebKitPage) async throws -> Int {
		try await page.webView.evaluateJavaScript(expression) as? Int ?? -1
	}

	/// Sends a press and its release through the window, as AppKit does, and waits until the page
	/// has seen the `keydown` and WebKit has had time to hand an unhandled one back.
	private func press(
		_ characters: String,
		keyCode: UInt16,
		modifiers: NSEvent.ModifierFlags = [],
		in fixture: Fixture
	) async throws {
		let downsBefore = try await number("window.downs", on: fixture.page)
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			let event = try #require(NSEvent.keyEvent(
				with: type,
				location: .zero,
				modifierFlags: modifiers,
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: fixture.window.windowNumber,
				context: nil,
				characters: characters,
				charactersIgnoringModifiers: characters,
				isARepeat: false,
				keyCode: keyCode
			))
			fixture.window.sendEvent(event)
			if type == .keyDown {
				for _ in 0 ..< 150 {
					if try await number("window.downs", on: fixture.page) > downsBefore { break }
					try await Task.sleep(for: .milliseconds(20))
				}
			}
		}
		try await Task.sleep(for: .milliseconds(300))
	}

	@Test
	internal func spaceAPlayerTogglesOnKeyUpStaysWithThePage() async throws {
		try await Self.routingKeysToTheirWindow {
			let fixture = try await fixture()
			defer { fixture.window.close() }

			try await press(" ", keyCode: 49, in: fixture)

			#expect(try await number("window.downs", on: fixture.page) == 1)
			#expect(try await number("window.toggles", on: fixture.page) == 1)
			#expect(fixture.recorder.keys.isEmpty)
		}
	}

	@Test
	internal func aTypedLetterThePageLeavesStaysWithThePage() async throws {
		try await Self.routingKeysToTheirWindow {
			let fixture = try await fixture()
			defer { fixture.window.close() }

			try await press("k", keyCode: 40, in: fixture)

			#expect(try await number("window.downs", on: fixture.page) == 1)
			#expect(fixture.recorder.keys.isEmpty)
		}
	}

	/// A held key's repeats can wait in numbers while the page is busy: each one the page leaves
	/// still stays with it.
	@Test
	internal func manyPressesWaitingForThePageAllStayWithIt() async throws {
		try await Self.routingKeysToTheirWindow {
			let fixture = try await fixture()
			defer { fixture.window.close() }

			// Every press sent before WebKit answers any of them.
			for index in 0 ..< 40 {
				let event = try #require(NSEvent.keyEvent(
					with: .keyDown,
					location: .zero,
					modifierFlags: [],
					timestamp: ProcessInfo.processInfo.systemUptime,
					windowNumber: fixture.window.windowNumber,
					context: nil,
					characters: " ",
					charactersIgnoringModifiers: " ",
					isARepeat: index > 0,
					keyCode: 49
				))
				fixture.window.sendEvent(event)
			}
			for _ in 0 ..< 150 {
				if try await number("window.downs", on: fixture.page) >= 40 { break }
				try await Task.sleep(for: .milliseconds(20))
			}
			try await Task.sleep(for: .milliseconds(500))

			#expect(try await number("window.downs", on: fixture.page) == 40)
			#expect(fixture.recorder.keys.isEmpty)
		}
	}

	@Test
	internal func anArrowThePageHandlesStaysWithThePage() async throws {
		try await Self.routingKeysToTheirWindow {
			let fixture = try await fixture()
			defer { fixture.window.close() }

			let arrow = String(Character(UnicodeScalar(UInt32(NSRightArrowFunctionKey))!))
			try await press(arrow, keyCode: 124, modifiers: [.function, .numericPad], in: fixture)

			#expect(try await number("window.seeks", on: fixture.page) == 1)
			#expect(fixture.recorder.keys.isEmpty)
		}
	}

	/// Keys that aren't typed text still go up the chain when the page leaves them, as before:
	/// Return and ⌃ keys, which the window and the menus may use. (WebKit keeps Escape itself.)
	@Test
	internal func returnAndControlKeysThePageLeavesStillGoOn() async throws {
		try await Self.routingKeysToTheirWindow {
			let fixture = try await fixture()
			defer { fixture.window.close() }

			try await press("\r", keyCode: 36, in: fixture)
			try await press("k", keyCode: 40, modifiers: [.control], in: fixture)

			#expect(try await number("window.downs", on: fixture.page) == 2)
			#expect(fixture.recorder.keys == [36, 40])
		}
	}

	@Test(arguments: [
		(" ", [], true),
		("k", [], true),
		("K", [.shift], true),
		("å", [.option], true),
		("1", [], true),
		("\r", [], false),
		("\t", [], false),
		("\u{1B}", [], false),
		("\u{7F}", [], false),
		(String(Character(UnicodeScalar(UInt32(NSRightArrowFunctionKey))!)), [.function], false),
		(String(Character(UnicodeScalar(UInt32(NSF5FunctionKey))!)), [.function], false),
		("k", [.command], false),
		("k", [.control], false),
		("", [], false),
	] as [(String, NSEvent.ModifierFlags, Bool)])
	internal func typedTextWithoutCommandOrControlEndsAtThePage(
		characters: String,
		modifiers: NSEvent.ModifierFlags,
		ends: Bool
	) throws {
		let event = try #require(NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: modifiers,
			timestamp: 0,
			windowNumber: 0,
			context: nil,
			characters: characters,
			charactersIgnoringModifiers: characters,
			isARepeat: false,
			keyCode: 0
		))
		#expect(WebKitPageView.endsAtThePage(event) == ends)
	}
}
