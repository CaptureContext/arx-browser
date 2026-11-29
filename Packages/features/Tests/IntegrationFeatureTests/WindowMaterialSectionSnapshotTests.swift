import AppKit
import AppUI
import BrowserCore
import Foundation
@testable import SettingsFeature
import SwiftUI
import Testing
import _ComposableArchitecture

/// Offscreen PNGs of Settings › Appearance & Sound › Window material (DEV-1408) with a new
/// install's values, light and dark, when `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(.renderTurn, .dependencies, .enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct WindowMaterialSectionSnapshotTests {
	@Test(arguments: [false, true])
	internal func windowMaterialSection(dark: Bool) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		let store = Store(initialState: SettingsAppearance.State()) { SettingsAppearance() }
		#expect(store.windowMaterials == .default)

		let size = CGSize(width: 640, height: 330)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.titled, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		window.titlebarAppearsTransparent = true
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		let host = NSHostingView(
			rootView: WindowMaterialSettingsSection(store: store)
				.padding(20)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
				.background(Color(nsColor: .windowBackgroundColor))
		)
		host.frame = .init(origin: .zero, size: size)
		window.contentView = host
		for _ in 0 ..< 6 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: Date().addingTimeInterval(0.05))
		}

		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: "settings-window-material-\(dark ? "dark" : "light").png"))
		window.close()
	}
}
