import AppKit
@testable import AppUI
import BrowserCore
import SwiftUI
import Testing

/// The media stack takes its rows' height in the layout pass that lays them out (DEV-1383), so
/// its frame and its rows change in one transaction. On `2f40d20` the height was a measurement
/// applied in a later update: in its first pass the stack was 1 point tall, whatever it held.
@MainActor
@Suite(.renderTurn)
internal struct SidebarMediaStackLayoutTests {
	private static let width: CGFloat = 240

	@Test(arguments: [1, 2, 3])
	internal func theStackIsItsRowsHeightInItsFirstLayoutPass(count: Int) {
		let row = Self.height(of: Self.player(1))
		#expect(row > 20)

		// At rest it shows one row, however many it holds.
		expectHeight(Self.height(of: Self.stack(count: count, expanded: false)), row)

		// Expanded, every row and the gaps between them.
		expectHeight(
			Self.height(of: Self.stack(count: count, expanded: true)),
			row * CGFloat(count) + 4 * CGFloat(count - 1)
		)
	}

	@Test
	internal func aLongStackStopsAtItsLimitAndScrolls() {
		expectHeight(Self.height(of: Self.stack(count: 8, expanded: true)), 140)
		expectHeight(Self.height(of: Self.stack(count: 8, expanded: false)), Self.height(of: Self.player(1)))
	}

	private func expectHeight(
		_ height: CGFloat,
		_ expected: CGFloat,
		sourceLocation: SourceLocation = #_sourceLocation
	) {
		#expect(abs(height - expected) < 0.5, "\(height) is not \(expected)", sourceLocation: sourceLocation)
	}

	/// The height the view asks for at this width, read before any later update can run.
	private static func height(of view: some View) -> CGFloat {
		let host = NSHostingView(rootView: view.frame(width: width))
		return host.fittingSize.height
	}

	private static func stack(
		count: Int,
		expanded: Bool
	) -> some View {
		let ids = (1...count).map(id)
		return SidebarMediaStack(ids: ids, restingID: ids[count - 1]) { id in
			player(Int(id.generation))
		}
		.environment(\.sidebarMediaStackHover, expanded)
		.environment(\.sidebarMediaHover, false)
	}

	private static func player(_ number: Int) -> some View {
		SidebarMediaPlayer(
			item: .init(
				id: id(number),
				title: "Media \(number)",
				subtitle: "capturecontext.dev",
				playback: .playing,
				canPause: true
			),
			canSeek: false,
			progress: { nil },
			onPlayPause: {},
			onSeek: { _ in },
			onOpen: {}
		)
		.environment(\.sidebarMediaHover, false)
	}

	private static func id(_ number: Int) -> BrowserMediaSource.ID {
		.init(
			tabID: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-0000000000\(String(format: "%02d", number))")!),
			profileID: .init(rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
			generation: UInt64(number)
		)
	}
}
