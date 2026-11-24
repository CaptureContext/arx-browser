#if DEBUG
import AppKit
import BrowserCore
import ChromiumBrowserEngine
import Foundation
import _ComposableArchitecture

/// What the overnight hand-check phases share: the hand checks owed on the changes merged on
/// 24 November, as app-smoke phases that run only with `ARX_SMOKE_OVERNIGHT=1` (the runner sets
/// each phase's own variable). Each opens its fixture page on the runner's loopback server in a
/// tab of its own, as a person would from the command bar, and drives the window with real key
/// presses and clicks, through the same paths a person's input takes.
@MainActor
internal enum OvernightHandCheck {
	/// A page beside the launch page, on the runner's fixture server.
	internal static func fixture(
		_ page: String,
		query: [URLQueryItem] = [],
		baseURL: URL
	) -> URL {
		let url = baseURL.deletingLastPathComponent().appending(path: page)
		return query.isEmpty ? url : url.appending(queryItems: query)
	}

	/// Opens `url` in a new tab of the main window from the command bar, as typing an address
	/// does, and waits for its page to load with `title`.
	internal static func openTab(
		_ url: URL,
		title: String,
		store: StoreOf<AppFeature>
	) async throws -> BrowserCore.Tab.ID {
		store.send(.main(.ui(.openCommand(.newTab))))
		try await HandCheckSmoke.wait("the command bar opens") { store.main.commandBar.isPresented }
		store.send(.main(.commandBar(.ui(.queryChanged(url.absoluteString)))))
		store.send(.main(.commandBar(.ui(.selected("destination")))))
		try await HandCheckSmoke.wait(
			"\(url.lastPathComponent) loads",
			seconds: 20,
			context: { "title=\(store.main.viewer.item.navigation.title)" }
		) {
			let navigation = store.main.viewer.item.navigation
			return navigation.title == title && !navigation.isLoading && navigation.url?.path() == url.path()
		}
		guard let tab = store.main.viewer.item.tab?.id else { throw HandCheckSmoke.Failure("the page has no tab") }
		return tab
	}

	/// Brings the main window to the front with the keyboard.
	internal static func makeKey(_ window: NSWindow) async throws {
		NSApp.activate()
		try await HandCheckSmoke.wait("the window becomes key", context: { "active=\(NSApp.isActive)" }) {
			window.makeKeyAndOrderFront(nil)
			return window.isKeyWindow
		}
	}

	/// Whether the tab's page view, or one inside it, has the window's keyboard focus.
	internal static func pageHasFocus(
		_ tab: BrowserCore.Tab.ID,
		engine: ChromiumBrowserEngine,
		window: NSWindow
	) -> Bool {
		guard
			window.isKeyWindow,
			let view = engine.contentHostFixtureView(tab),
			let responder = window.firstResponder as? NSView
		else { return false }

		return responder.isDescendant(of: view)
	}

	/// The tab's title, as its engine reports it.
	internal static func title(
		_ tab: BrowserCore.Tab.ID,
		engine: ChromiumBrowserEngine
	) -> String? {
		engine.client.snapshot(tab)?.navigation.title
	}

	/// An arrow key's down and up, as the keyboard sends it, to the window's first responder.
	internal static func arrow(
		_ key: Arrow,
		in window: NSWindow
	) throws {
		for type in [NSEvent.EventType.keyDown, .keyUp] {
			guard let event = NSEvent.keyEvent(
				with: type,
				location: .zero,
				modifierFlags: [.numericPad, .function],
				timestamp: ProcessInfo.processInfo.systemUptime,
				windowNumber: window.windowNumber,
				context: nil,
				characters: key.characters,
				charactersIgnoringModifiers: key.characters,
				isARepeat: false,
				keyCode: key.keyCode
			) else { throw HandCheckSmoke.Failure("no key event for \(key)") }

			window.sendEvent(event)
		}
	}

	internal enum Arrow: CustomStringConvertible {
		case left
		case right
		case down
		case up

		internal var keyCode: UInt16 {
			switch self {
			case .left: 123
			case .right: 124
			case .down: 125
			case .up: 126
			}
		}

		internal var characters: String {
			let scalar: Int = switch self {
			case .left: NSLeftArrowFunctionKey
			case .right: NSRightArrowFunctionKey
			case .down: NSDownArrowFunctionKey
			case .up: NSUpArrowFunctionKey
			}
			return String(Character(UnicodeScalar(UInt32(scalar))!))
		}

		internal var description: String {
			switch self {
			case .left: "←"
			case .right: "→"
			case .down: "↓"
			case .up: "↑"
			}
		}
	}

	/// The middle of the first element in `window`'s accessibility tree whose identifier or
	/// label is `name`, in the window's coordinates.
	internal static func accessibilityCenter(
		named name: String,
		in window: NSWindow
	) -> NSPoint? {
		let element = HandCheckSmoke.accessibilityElements(in: window).first { element in
			element.accessibilityIdentifier() == name || element.accessibilityLabel() == name
		}
		guard let frame = element?.accessibilityFrame(), !frame.isEmpty else { return nil }
		return window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY))
	}
}
#endif
