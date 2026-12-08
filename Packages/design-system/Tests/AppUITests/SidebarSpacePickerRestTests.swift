@testable import AppUI
import Foundation
import Testing

/// DEV-1478: at rest the condensed footer is one even row of dots, the current space's dot
/// included, wherever the current space is. A hover still shows its icon and spreads the dots
/// beside it.
internal struct SidebarSpacePickerRestTests {
	/// Where each dot is drawn: its cell's middle, moved by its nudge.
	private static func centers(_ layout: SidebarSpacePickerLayout) -> [CGFloat] {
		layout.frames.indices.map { index in
			(layout.frames[index].lowerBound + layout.frames[index].upperBound) / 2 + layout.nudge(index)
		}
	}

	@Test(arguments: [6, 10, 16], [140, 216, 300] as [CGFloat])
	internal func atRestEveryDotIsTheSameDistanceFromTheNext(
		count: Int,
		available: CGFloat
	) {
		let layout = SidebarSpacePickerLayout(count: count, available: available)
		guard layout.isDotted else { return }

		// No space is an icon at rest, the current one included.
		#expect(layout.iconIndex == nil)
		#expect(layout.collapsed == Set(0..<count))

		let centers = Self.centers(layout)
		let gaps = zip(centers.dropFirst(), centers).map { $0 - $1 }
		let first = gaps[0]
		#expect(gaps.allSatisfy { abs($0 - first) < 0.001 }, "\(count) spaces in \(available): \(gaps)")
	}

	/// A hover is the one thing that shows an icon among dots and moves its neighbours aside.
	@Test
	internal func aHoverStillSpreadsTheDotsBesideItsIcon() {
		// 40 spaces in 200 points: dots tight enough that the icon pushes its neighbours.
		let layout = SidebarSpacePickerLayout(count: 40, available: 200, hoveredIndex: 20)
		#expect(layout.iconIndex == 20)
		#expect(layout.nudge(19) < 0)
		#expect(layout.nudge(21) > 0)
		#expect(layout.nudge(10) == 0)
	}
}
