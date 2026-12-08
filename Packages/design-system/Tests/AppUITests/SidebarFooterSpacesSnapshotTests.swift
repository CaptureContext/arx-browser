import AppKit
@testable import AppUI
import BrowserCore
import Foundation
import SwiftUI
import Testing

/// DEV-1406: the sidebar footer as the window composes it, the Library button, the spaces
/// and +, at a few counts and sidebar widths, when `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: SidebarChromeSnapshot.directory != nil)
)
internal struct SidebarFooterSpacesSnapshotTests {
	private static let symbols = [
		"bookmark.fill",
		"person.2.fill",
		"chevron.left.forwardslash.chevron.right",
		"airplane",
		"basket.fill",
		"paintpalette.fill",
		"cloud",
		"circle.fill",
		"star",
	]

	/// The fifth space is selected, as in the report; `selected: 0` puts the one icon among
	/// dots at the row's end, where it's the first thing a tight edge would clip.
	@Test(arguments: [3, 6, 10, 16], [240, 322, 420] as [CGFloat])
	internal func footer(
		count: Int,
		width: CGFloat
	) throws {
		for selected in [4, 0] {
			try SidebarChromeSnapshot.write(
				Self.footer(count: count, selected: min(selected, count - 1)),
				size: .init(width: width, height: 64),
				appearance: .darkAqua,
				name: "footer-\(count)-spaces-\(Int(width))pt-selected-\(min(selected, count - 1) + 1)"
			)
		}
	}

	/// DEV-1478: ten spaces as dots in the default sidebar at rest, the current space first, in
	/// the middle and last, in light and dark. Every dot sits the same distance from the next, the
	/// current space's included; only its strength marks it.
	@Test(arguments: [0, 4, 9])
	internal func dotsAtRestAreEvenlySpaced(selected: Int) throws {
		for appearance in [NSAppearance.Name.aqua, .darkAqua] {
			try SidebarChromeSnapshot.write(
				Self.footer(count: 10, selected: selected),
				size: .init(width: 322, height: 64),
				appearance: appearance,
				name: "footer-10-spaces-at-rest-selected-\(selected + 1)"
			)
		}
	}

	private static func footer(
		count: Int,
		selected: Int
	) -> some View {
		let spaces = (0 ..< count).map { index in
			SidebarSpacePickerEntry(
				id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
				name: "Space \(index + 1)",
				symbol: symbols[index % symbols.count]
			)
		}
		let selectedID = spaces[selected].id

		return VStack(spacing: 0) {
			Spacer(minLength: 0)
			HStack(spacing: BrowserMetrics.SpaceSwitcher.spacing) {
				SidebarLibraryButton(isOpen: false, title: "Library", shortcut: []) {}
				SidebarSpacePicker(
					spaces: spaces,
					selectedID: selectedID,
					canReorder: true,
					onMove: { _, _ in }
				) { space, state in
					SidebarSpaceButton(
						name: space.name,
						symbol: space.symbol,
						isSelected: space.id == selectedID,
						isCollapsed: state.isCollapsed,
						width: state.width,
						nudge: state.nudge,
						onSelect: {},
						onDropTabs: { _ in }
					)
				}
				SidebarCreateButton(help: "New Tab", sections: [])
			}
			.buttonStyle(.plain)
			.font(.system(size: BrowserMetrics.SpaceSwitcher.symbolSize - 2, weight: .medium))
			.foregroundStyle(BrowserTheme.secondary)
			.padding(.horizontal, 14)
			.frame(height: BrowserMetrics.SpaceSwitcher.height)
		}
	}
}
