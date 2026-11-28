import AppKit
@testable import AppUI
import BrowserCore
import SwiftUI
import Testing

/// DEV-1390: the selected row and the open favorite over see-through chrome without color, over a
/// stand-in for the blurred desktop (offscreen drawing has no desktop to blur): a dark and a
/// light one, in light and dark, beside the same sidebar on solid chrome. Written when
/// `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: SidebarChromeSnapshot.directory != nil)
)
internal struct SelectedRowSeeThroughSnapshotTests {
	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	internal func overSeeThroughChrome(_ appearance: NSAppearance.Name) throws {
		for desktop in Desktop.allCases {
			try SidebarChromeSnapshot.write(
				Self.sidebar
					.background { desktop.standIn(isDark: appearance == .darkAqua) }
					.environment(\.browserChromeIsSeeThrough, true)
					.environment(\.browserChromeTint, .init(hue: 20, intensity: 0)),
				size: Self.size,
				appearance: appearance,
				name: "selected-row-see-through-\(desktop.rawValue)-desktop"
			)
		}
	}

	/// The same sidebar on solid chrome, which keeps the opaque fill.
	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	internal func overSolidChrome(_ appearance: NSAppearance.Name) throws {
		try SidebarChromeSnapshot.write(
			Self.sidebar,
			size: Self.size,
			appearance: appearance,
			name: "selected-row-solid"
		)
	}

	private static let size: CGSize = .init(width: 286, height: 400)

	private static var sidebar: some View {
		VStack(spacing: 12) {
			FavoritesGrid(
				items: [
					.init(id: .tab(id(10)), title: "Mail", symbol: "envelope.fill", tint: .blue),
					.init(id: .tab(id(11)), title: "Calendar", symbol: "calendar", tint: .orange),
					.init(id: .tab(id(12)), title: "Notes", symbol: "note.text", tint: .yellow),
				],
				selectedID: .tab(id(11)),
				availableHeight: 400,
				onAction: { _ in }
			)
			.padding(.horizontal, 10)
			.padding(.top, 12)
			SidebarChromeFixture.sidebar(savedItemCount: 4)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private static func id(_ value: UInt8) -> UUID {
		UUID(uuid: (value, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
	}

	/// What's behind the window.
	private enum Desktop: String, CaseIterable {
		case dark
		case light

		/// A picture with large shapes, blurred and veiled as the window material leaves a
		/// desktop: darkened in dark appearance, lightened in light.
		@MainActor
		fileprivate func standIn(isDark: Bool) -> some View {
			let colors: [Color] = switch self {
			case .dark: [.init(red: 0.25, green: 0.1, blue: 0.45), .init(red: 0.05, green: 0.1, blue: 0.3), .init(red: 0.5, green: 0.15, blue: 0.3)]
			case .light: [.init(red: 0.95, green: 0.8, blue: 0.5), .init(red: 0.6, green: 0.85, blue: 0.95), .init(red: 0.98, green: 0.98, blue: 0.95)]
			}
			return ZStack {
				LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
				Circle()
					.fill(colors[2])
					.frame(width: 180, height: 180)
					.offset(x: 60, y: -40)
				Rectangle()
					.fill(colors[1])
					.frame(width: 120, height: 400)
					.rotationEffect(.degrees(30))
					.offset(x: -70, y: 90)
			}
			.blur(radius: 24)
			.overlay { (isDark ? Color.black : Color.white).opacity(0.45) }
			.clipped()
		}
	}
}
