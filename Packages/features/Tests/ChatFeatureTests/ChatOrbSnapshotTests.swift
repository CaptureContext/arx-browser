import AgentClient
import AppKit
import AppUI
import Foundation
import SwiftUI
import Testing

@testable import ChatFeature

/// Offscreen PNGs of the in-progress orbs when `ARX_DESIGN_SNAPSHOTS` names a directory: each
/// design, moving and under Reduce Motion, and the progress line at each step, light and dark.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct ChatOrbSnapshotTests {
	private static let designs: [(name: String, design: ChatOrbDesign)] = [
		("Breathing", .breathing),
		("Searching", .searching),
		("Connecting", .connecting),
		("Working", .working),
		("Composing", .composing),
	]

	@Test
	internal func designs() throws {
		let turn = ChatTurn(prompt: "Hi", attachments: [], promptID: UUID(1), replyID: UUID(2))
		for dark in [false, true] {
			let view = VStack(alignment: .leading, spacing: 14) {
				Grid(horizontalSpacing: 18, verticalSpacing: 12) {
					GridRow {
						Text(verbatim: "")
						ForEach(Self.designs, id: \.name) { item in
							Text(verbatim: item.name)
						}
					}
					GridRow {
						Text(verbatim: "Moving")
						ForEach(Self.designs, id: \.name) { item in
							ChatOrb(design: item.design, size: ChatMetrics.progressOrb)
						}
					}
					GridRow {
						Text(verbatim: "Still")
						ForEach(Self.designs, id: \.name) { item in
							ChatOrb(design: item.design, size: ChatMetrics.progressOrb, forcesStill: true)
						}
					}
					GridRow {
						Text(verbatim: "48 pt")
						ForEach(Self.designs, id: \.name) { item in
							ChatOrb(design: item.design, size: 48)
						}
					}
				}
				ChatProgress(turn: turn, reply: nil)
				ChatProgress(
					turn: .init(prompt: "Hi", attachments: [], promptID: UUID(1), replyID: UUID(2), retry: .init(attempt: 2, maxAttempts: 3)),
					reply: nil
				)
			}
			.font(.system(size: 11))
			.foregroundStyle(.secondary)
			.padding(20)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.background(BrowserChromeBackground(textured: true))
			try Self.write(
				view,
				size: .init(width: 460, height: 250),
				dark: dark,
				name: "chat-orbs-\(dark ? "dark" : "light").png"
			)
		}
	}

	private static func write(
		_ view: some View,
		size: CGSize,
		dark: Bool,
		name: String
	) throws {
		let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"]))
		let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
		host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
		host.frame = CGRect(origin: .zero, size: size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<6 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: name))
		window.close()
	}
}
