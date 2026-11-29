import AppKit
import AppUI
import BrowserCore
import BrowserSurfaceClient
import Foundation
import PeekFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

/// Writes offscreen PNGs of a Peek's card while its page loads (DEV-1424), light and dark, when
/// `ARX_DESIGN_SNAPSHOTS` names a directory: the loading line above the card and the buttons
/// beside its top corner.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized, .enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct PeekCardSnapshotTests {
	@Test(arguments: [false, true])
	internal func loadingCard(dark: Bool) throws {
		let client = BrowserSurfaceClient(
			attach: { _, host in
				guard host.subviews.isEmpty else { return }
				let page = NSView(frame: host.bounds)
				page.wantsLayer = true
				page.layer?.backgroundColor = (dark ? NSColor(white: 0.07, alpha: 1) : .white).cgColor
				page.autoresizingMask = [.width, .height]
				host.addSubview(page)
			},
			detach: { _ in }
		)
		let tab = BrowserCore.Tab(
			id: .init(rawValue: UUID(1424)),
			profileID: .init(rawValue: UUID(1)),
			restoration: .init(title: "Changelog", url: URL(string: "https://arx.example/changelog")!)
		)
		var state = PeekFeature.State(
			id: UUID(1425),
			source: .init(
				windowID: UUID(1426),
				paneID: UUID(1427),
				tabID: nil,
				spaceID: .init(rawValue: UUID(1428)),
				profileID: tab.profileID,
				identity: "Default"
			),
			tab: tab,
			isTemporary: true
		)
		state.viewer.tab = tab
		state.viewer.navigation = .init(url: tab.restoration.url, title: "Changelog", isLoading: true)
		let store = Store(initialState: state) { PeekFeature() }
		let view = PeekView(store: store, surface: client)
			.frame(width: 620, height: 360)
			.padding(.horizontal, 60)
			.padding(.vertical, 24)
			.background { BrowserChromeBackground(textured: false) }
		try Self.write(view, name: "peek-card-loading-\(dark ? "dark" : "light").png", dark: dark)
	}

	private static func write(
		_ view: some View,
		name: String,
		dark: Bool
	) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let host = NSHostingView(rootView: view.fixedSize())
		host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		host.frame = .init(origin: .zero, size: host.fittingSize)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.appearance = host.appearance
		window.contentView = host

		// Long enough for the loading line to be part of the way through its track.
		for _ in 0..<10 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: name))
		window.contentView = nil
		window.close()
	}
}
