@testable import AppUI
import CustomDump
import Foundation
import Testing

/// DEV-1418: a folder's rows each opened by their own share of their height, bottom edge first,
/// so for the first third of the spring the room they made showed only the space under each row
/// and its margin: an empty gap, then every row at once. They open as one sheet sliding out from
/// under the folder, so a whole row is out by the second frame.
internal struct SidebarRowBlockTests {
	private static let count: Int = 5

	private static func shares(at progress: CGFloat) -> [CGFloat] {
		(0..<count).map { SidebarRowBlock(index: $0, count: count).share(at: progress) }
	}

	/// The points of a row in view before any of its title is: the space under it and the margin
	/// under its text, which is about a third of the row's height tall.
	private static let blankEdge: CGFloat = BrowserMetrics.Row.spacing + BrowserMetrics.Row.height / 3

	private static let pitch: CGFloat = BrowserMetrics.Row.height + BrowserMetrics.Row.spacing

	/// Two frames in, at 60 a second, the last row shows its title. On their own, every row
	/// showed less than its blank edge until the fourth frame.
	@Test
	internal func aRowsTitleIsInViewFromTheSecondFrame() {
		let progress: CGFloat = SidebarRowMotion.progress(at: 2.0 / 60)
		let last: CGFloat = SidebarRowReveal(progress: progress, block: .init(index: Self.count - 1, count: Self.count)).shown
		#expect(last * Self.pitch > Self.blankEdge)

		// What each row showed before, which is why the gap was empty.
		let alone: CGFloat = SidebarRowReveal(progress: progress).shown
		#expect(alone * Self.pitch < Self.blankEdge)
		#expect(SidebarRowMotion.progress(at: 3.0 / 60) * Self.pitch < Self.blankEdge)
	}

	/// The sheet is as tall as the rows' own shares added up, so the rows below move as before.
	@Test
	internal func theRowsTogetherAreAsTallAsTheyWereApart() {
		for progress: CGFloat in stride(from: 0.0, through: 1.0, by: 0.05) {
			let total: CGFloat = Self.shares(at: progress).reduce(0, +)
			#expect(abs(total - progress * CGFloat(Self.count)) < 0.000_1)
		}
	}

	/// The last row comes out first and whole, then the one above it.
	@Test
	internal func theSheetSlidesOutFromUnderTheFolder() {
		expectNoDifference(Self.shares(at: 0), [0, 0, 0, 0, 0])
		expectNoDifference(Self.shares(at: 0.5), [0, 0, 0.5, 1, 1])
		expectNoDifference(Self.shares(at: 1), [1, 1, 1, 1, 1])
	}

	/// The spring's overshoot leaves the rows in place.
	@Test
	internal func theOvershootIsClamped() {
		expectNoDifference(Self.shares(at: 1.02), [1, 1, 1, 1, 1])
		expectNoDifference(Self.shares(at: -0.02), [0, 0, 0, 0, 0])
	}

	/// A row on its own, a new tab or a closed one, moves as it did.
	@Test
	internal func oneRowIsItsOwnSheet() {
		for progress: CGFloat in [0, 0.25, 0.6, 1] {
			#expect(SidebarRowBlock(index: 0, count: 1).share(at: progress) == progress)
			#expect(SidebarRowReveal(progress: progress).shown == progress)
		}
	}
}
