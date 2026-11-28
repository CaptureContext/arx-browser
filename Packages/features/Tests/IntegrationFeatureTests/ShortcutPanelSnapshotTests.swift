import AppKit
@testable import AppFeature
import AppUI
import BrowserCore
import Foundation
@testable import SettingsFeature
import SwiftUI
import Testing
import _ComposableArchitecture

/// Offscreen PNGs of Settings › Shortcuts with its panel (DEV-1416), one per state the design
/// draws, when `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(.renderTurn, .dependencies, .enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct ShortcutPanelSnapshotTests {
	internal enum Scene: String, CaseIterable, Sendable {
		case nothingSelected = "nothing-selected"
		case rowSelected = "row-selected"
		case noShortcut = "no-shortcut"
		case recording
		case ownOption = "own-option"
		case scrolledToEnd = "scrolled-to-end"

		/// The already-assigned step, which the design doesn't draw.
		case alreadyAssigned = "already-assigned"
	}

	@Test(arguments: Scene.allCases, [false, true])
	internal func shortcutPanel(_ scene: Scene, dark: Bool) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let organization = IntegrationFeatureTests().fixture()
		var state = SettingsFeature.State()
		state.category = .shortcuts
		state.$keyboardShortcuts.withLock { $0 = [] }
		state.$shortcutConflictChoices.withLock { $0 = [] }
		state.$commandAliases.withLock {
			$0 = scene == .rowSelected ? [.init(command: .toggleSidebar, alias: "sb")] : []
		}
		let store = Store(initialState: state) {
			SettingsFeature()
		} withDependencies: {
			$0.defaultBrowser = .unavailable
		}
		switch scene {
		case .nothingSelected, .ownOption, .scrolledToEnd:
			break

		case .rowSelected:
			store.send(.shortcuts(.ui(.selectKeyboardCommand(.toggleSidebar))))

		case .noShortcut:
			store.send(.shortcuts(.ui(.selectKeyboardCommand(.newSpace))))

		case .recording:
			store.send(.shortcuts(.ui(.recordKeyboardShortcut(.newSpace))))

		case .alreadyAssigned:
			store.send(.shortcuts(.ui(.recordKeyboardShortcut(.reload))))
			store.send(.shortcuts(.ui(.assignKeyboardShortcut(.reload, .init(key: "t")))))
		}
		let size = CGSize(width: SettingsWindowSize.width, height: SettingsWindowSize.height)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.titled, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		window.titlebarAppearsTransparent = true
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		let shortcuts = BrowserCommand.allCases.map { $0.settingsShortcut(bindings: store.keyboardShortcuts) }
		let host = NSHostingView(rootView: SettingsView(store: store, organization: organization, shortcuts: shortcuts))
		host.frame = .init(origin: .zero, size: size)
		window.contentView = host
		Self.settle(host, turns: 6)

		// ↓ from the row above scrolls a row far down the list into view.
		if scene == .ownOption {
			store.send(.shortcuts(.ui(.selectKeyboardCommand(.newPrivateWindow))))
			Self.settle(host, turns: 6)
			let down = try #require(NSEvent.keyEvent(
				with: .keyDown,
				location: .zero,
				modifierFlags: [.function, .numericPad],
				timestamp: 0,
				windowNumber: window.windowNumber,
				context: nil,
				characters: "\u{F701}",
				charactersIgnoringModifiers: "\u{F701}",
				isARepeat: false,
				keyCode: 125
			))
			window.sendEvent(down)
			Self.settle(host, turns: 20)
			#expect(store.shortcuts.selectedCommand == .littleArx)
		}
		if scene == .scrolledToEnd {
			store.send(.shortcuts(.ui(.selectKeyboardCommand(.quit))))
			Self.settle(host, turns: 6)
			let scrollView = try #require(Self.scrollViews(in: host).max { $0.frame.width < $1.frame.width })
			let end = max((scrollView.documentView?.frame.height ?? 0) - scrollView.contentView.bounds.height, 0)
			scrollView.contentView.scroll(to: .init(x: 0, y: end))
			scrollView.reflectScrolledClipView(scrollView.contentView)
			Self.settle(host, turns: 8)
		}
		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: "settings-shortcuts-panel-\(scene.rawValue)-\(dark ? "dark" : "light").png"))
		window.close()
	}

	private static func settle(
		_ host: NSView,
		turns: Int
	) {
		for _ in 0..<turns {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
	}

	private static func scrollViews(in view: NSView) -> [NSScrollView] {
		((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
	}
}
