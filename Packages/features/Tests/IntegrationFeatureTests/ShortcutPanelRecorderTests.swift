import AppKit
@testable import AppFeature
import AppUI
import BrowserCore
import Foundation
@testable import SettingsFeature
import SwiftUI
import Testing
import _ComposableArchitecture

/// Recording in Settings › Shortcuts' panel (DEV-1416), in a real window kept off screen: the
/// recorder takes the keys from the list, Escape gives them back, and keys going elsewhere end
/// the recording.
@MainActor
@Suite(.renderTurn, .dependencies)
internal struct ShortcutPanelRecorderTests {
	@Test
	internal func theRecorderTakesTheKeysAndEscapeCancels() throws {
		let (store, window, host) = makeWindow()
		defer { window.close() }

		// The row is chosen first, so the list has the keys when the recording starts.
		store.send(.shortcuts(.ui(.selectKeyboardCommand(.reload))))
		Self.settle(host)
		store.send(.shortcuts(.ui(.recordSelectedKeyboardShortcut)))
		Self.settle(host)
		#expect(store.shortcuts.recordingCommand == .reload)
		let recorder = try #require(Self.recorder(in: host))
		#expect(window.firstResponder === recorder)

		let escape = try #require(NSEvent.keyEvent(
			with: .keyDown,
			location: .zero,
			modifierFlags: [],
			timestamp: 0,
			windowNumber: window.windowNumber,
			context: nil,
			characters: "\u{1B}",
			charactersIgnoringModifiers: "\u{1B}",
			isARepeat: false,
			keyCode: 53
		))
		recorder.keyDown(with: escape)
		Self.settle(host)
		#expect(store.shortcuts.recordingCommand == nil)
		#expect(store.shortcuts.selectedCommand == .reload)
		#expect(Self.recorder(in: host) == nil)
	}

	@Test
	internal func keysGoingElsewhereEndTheRecording() throws {
		let (store, window, host) = makeWindow()
		defer { window.close() }

		store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
		Self.settle(host)
		#expect(window.firstResponder === Self.recorder(in: host))

		window.makeFirstResponder(nil)
		Self.settle(host)
		#expect(store.shortcuts.recordingCommand == nil)
		#expect(store.shortcuts.selectedCommand == .reload)

		// The list doesn't take the keys back from whatever has them now.
		#expect(window.firstResponder === window)
	}

	private func makeWindow() -> (StoreOf<SettingsFeature>, NSWindow, NSView) {
		var state = SettingsFeature.State()
		state.category = .shortcuts
		state.$keyboardShortcuts.withLock { $0 = [] }
		let store = Store(initialState: state) {
			SettingsFeature()
		} withDependencies: {
			$0.defaultBrowser = .unavailable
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
				shortcuts: BrowserCommand.allCases.map { $0.settingsShortcut(bindings: []) }
			)
		)
		host.frame = .init(origin: .zero, size: size)
		window.contentView = host
		Self.settle(host)
		return (store, window, host)
	}

	private static func settle(_ host: NSView) {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
	}

	private static func recorder(in view: NSView) -> ShortcutRecorder.RecorderView? {
		(view as? ShortcutRecorder.RecorderView) ?? view.subviews.lazy.compactMap { recorder(in: $0) }.first
	}
}
