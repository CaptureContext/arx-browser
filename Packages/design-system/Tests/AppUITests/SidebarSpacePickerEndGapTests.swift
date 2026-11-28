import AppUI
import Foundation
import Testing

/// DEV-1406: the footer's spaces reach the picker's ends, so the first and last sit about as
/// far from the Library button and + as they do from each other.
@Suite
internal struct SidebarSpacePickerEndGapTests {
	private typealias Metrics = BrowserMetrics.SpaceSwitcher

	/// The footer's padding on each side, as the window lays it out.
	private static let footerPadding: CGFloat = 14

	/// The room the picker gives its layout in a sidebar `width` wide: what's left between the
	/// Library button and +, less the room kept at the picker's ends.
	private static func room(sidebar width: CGFloat) -> CGFloat {
		width - 2 * (footerPadding + Metrics.buttonSize + Metrics.spacing + Metrics.edgeInset)
	}

	/// From the middle of the Library button or + to the middle of the nearest icon or dot,
	/// in a row that fills its room.
	private static func endGap(itemWidth: CGFloat) -> CGFloat {
		Metrics.buttonSize / 2 + Metrics.spacing + Metrics.edgeInset + itemWidth / 2
	}

	/// The reported footer: ten spaces as dots in a 322-point sidebar. The dots were 21.8 points
	/// apart and 35.9 from the buttons; now they're 22.9 apart and 31 from the buttons.
	@Test
	internal func tenDotsInTheDefaultSidebarReachThePickersEnds() {
		let room = Self.room(sidebar: 322)
		let layout = SidebarSpacePickerLayout(count: 10, selectedIndex: 4, available: room)

		#expect(layout.isDotted)
		#expect(!layout.scrolls)
		#expect(room == 216)

		// The first dot starts where the room does and the last ends where it does: only the
		// outer half gaps reach past it.
		#expect(abs(layout.contentWidth - 2 * layout.edgePadding - room) < 0.001)
		#expect(abs(layout.spacing - 116.0 / 9) < 0.001)
		#expect(Self.endGap(itemWidth: Metrics.dotWidth) == 31)
	}

	/// A row that fills its room starts and ends on an icon or a dot, at every count and width.
	@Test(arguments: [3, 6, 10, 16], [240, 322, 420] as [CGFloat])
	internal func aFullRowStartsAndEndsOnASpace(
		count: Int,
		sidebar: CGFloat
	) {
		let room = Self.room(sidebar: sidebar)
		let layout = SidebarSpacePickerLayout(count: count, selectedIndex: 0, available: room)
		let drawn = layout.contentWidth - 2 * layout.edgePadding

		if layout.scrolls {
			#expect(layout.spacing == Metrics.minimumSpacing)
			#expect(drawn > room)
		} else {
			// Never wider than the room; narrower only once the gaps are at their widest.
			#expect(drawn <= room + 0.001)
			let widest = layout.isDotted ? Metrics.maximumDotSpacing : Metrics.maximumSpacing
			#expect(abs(drawn - room) < 0.001 || layout.spacing == widest)
		}
	}

	/// Spaces never sit further from each other than the end ones do from the buttons, so the
	/// row can't read as two buttons with a stretched row between them.
	@Test
	internal func theWidestGapsStayWithinTheEndGap() {
		#expect(Metrics.buttonSize + Metrics.maximumSpacing <= Self.endGap(itemWidth: Metrics.buttonSize))
		#expect(Metrics.dotWidth + Metrics.maximumDotSpacing <= Self.endGap(itemWidth: Metrics.dotWidth))
	}

	/// What draws past an end dot's hit area at the tightest dots: half the widest icon, or the
	/// dot itself nudged outward by an icon beside it. The picker keeps that much room.
	@Test
	internal func theEndsKeepRoomForAnIconOrANudgedDot() {
		let layout = SidebarSpacePickerLayout(count: 40, selectedIndex: 1, available: 200)
		let iconOverhang = (Metrics.iconMaximumWidth - Metrics.dotWidth) / 2
		let dotOverhang = abs(layout.nudge(0)) + Metrics.dotSize / 2 - Metrics.dotWidth / 2

		#expect(layout.scrolls)
		#expect(abs(layout.nudge(0)) == SidebarSpacePickerLayout.iconReach - Metrics.dotWidth - Metrics.minimumSpacing)
		#expect(Metrics.edgeInset >= iconOverhang)
		#expect(Metrics.edgeInset >= dotOverhang)

		// The outer half gap never takes more than the room kept, while the row scrolls.
		#expect(layout.edgePadding <= Metrics.edgeInset)
	}

	/// One space keeps a full cell, and no spaces lay out as nothing.
	@Test
	internal func oneSpaceAndNone() {
		let one = SidebarSpacePickerLayout(count: 1, selectedIndex: 0, available: 216)
		let none = SidebarSpacePickerLayout(count: 0, selectedIndex: nil, available: 216)

		#expect(!one.isDotted)
		#expect(one.cellWidth(0) == Metrics.buttonSize + Metrics.maximumSpacing)
		#expect(none.frames.isEmpty)
		#expect(none.contentWidth == 0)
	}
}
