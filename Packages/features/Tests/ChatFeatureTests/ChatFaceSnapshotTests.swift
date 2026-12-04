import AgentClient
import AppKit
import AppUI
import Foundation
import SwiftUI
import Testing

@testable import ChatFeature

/// Offscreen PNGs of the assistant's face when `ARX_DESIGN_SNAPSHOTS` names a directory: every
/// mood at the transcript's size and chat info's, moving and under Reduce Motion, light and dark.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ARX_DESIGN_SNAPSHOTS"] != nil))
internal struct ChatFaceSnapshotTests {
	private static let moods: [(name: String, mood: ChatFaceMood)] = [
		("Idle", .idle),
		("Thinking", .thinking),
		("Tool", .looking),
		("Writing", .writing),
	]

	@Test
	internal func moods() throws {
		for dark in [false, true] {
			let view = Grid(horizontalSpacing: 18, verticalSpacing: 12) {
				GridRow {
					Text(verbatim: "")
					ForEach(Self.moods, id: \.name) { item in
						Text(verbatim: item.name)
					}
				}
				ForEach([ChatMetrics.progressFace, 52], id: \.self) { size in
					GridRow {
						Text(verbatim: "\(Int(size)) pt")
						ForEach(Self.moods, id: \.name) { item in
							ChatFace(mood: item.mood, size: size)
						}
					}
					GridRow {
						Text(verbatim: "Still")
						ForEach(Self.moods, id: \.name) { item in
							ChatFace(mood: item.mood, size: size, forcesStill: true)
						}
					}
				}
				GridRow {
					Text(verbatim: "Label")
					ChatProgress(
						turn: .init(prompt: "Hi", attachments: [], promptID: UUID(1), replyID: UUID(2)),
						isWriting: false
					)
					.gridCellColumns(4)
				}
			}
			.font(.system(size: 11))
			.foregroundStyle(.secondary)
			.padding(20)
			.background(BrowserChromeBackground(textured: true))
			try Self.write(
				view,
				size: .init(width: 420, height: 290),
				dark: dark,
				name: "chat-face-\(dark ? "dark" : "light").png"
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
