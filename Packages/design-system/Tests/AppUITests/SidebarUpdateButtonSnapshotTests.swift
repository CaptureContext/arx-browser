import AppKit
@testable import AppUI
import BrowserCore
import Foundation
import SwiftUI
import Testing

/// DEV-1437: the sidebar footer's Update pill beside the Library, the spaces and +, at the
/// narrowest, standard and a wide sidebar, collapsed and revealed, on the right, and over
/// see-through chrome, light and dark, when `ARX_DESIGN_SNAPSHOTS` names a directory.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: SidebarChromeSnapshot.directory != nil)
)
internal struct SidebarUpdateButtonSnapshotTests {
	private static let appearances: [NSAppearance.Name] = [.aqua, .darkAqua]
	private static let symbols = ["bookmark.fill", "person.2.fill", "airplane", "basket.fill", "paintpalette.fill", "cloud"]

	/// The footer alone, at the narrowest width (216), the standard one (286) and a wide one,
	/// with few and many spaces, the pill at rest and hovered.
	@Test(arguments: [216, 286, 420] as [CGFloat], [3, 10])
	internal func footer(
		width: CGFloat,
		count: Int
	) throws {
		for appearance in Self.appearances {
			for hovered in [false, true] {
				try SidebarChromeSnapshot.write(
					VStack(spacing: 0) {
						Spacer(minLength: 0)
						Self.footer(count: count, stage: .available, hovered: hovered)
					},
					size: .init(width: width, height: 64),
					appearance: appearance,
					name: "update-pill-footer-\(Int(width))pt-\(count)-spaces\(hovered ? "-hovered" : "")"
				)
			}
		}
	}

	/// The footer without the pill, the same widths, for comparison.
	@Test(arguments: [216, 286] as [CGFloat])
	internal func footerWithoutAnUpdate(width: CGFloat) throws {
		for appearance in Self.appearances {
			try SidebarChromeSnapshot.write(
				VStack(spacing: 0) {
					Spacer(minLength: 0)
					Self.footer(count: 10, stage: nil)
				},
				size: .init(width: width, height: 64),
				appearance: appearance,
				name: "update-pill-footer-\(Int(width))pt-10-spaces-no-update"
			)
		}
	}

	/// The whole sidebar with the pill in its footer, pinned at the narrowest and standard widths.
	@Test(arguments: [216, 286] as [CGFloat])
	internal func sidebar(width: CGFloat) throws {
		for appearance in Self.appearances {
			try SidebarChromeSnapshot.write(
				SidebarChromeFixture.sidebar(width: width) { Self.footer(count: 4, stage: .readyToInstall) },
				size: .init(width: width, height: 420),
				appearance: appearance,
				name: "update-pill-sidebar-\(Int(width))pt"
			)
		}
	}

	/// Over see-through chrome, with a picture behind the window's sidebar.
	@Test
	internal func seeThrough() throws {
		for appearance in Self.appearances {
			try SidebarChromeSnapshot.write(
				SidebarChromeFixture.sidebar { Self.footer(count: 4, stage: .available) }
					.environment(\.browserChromeIsSeeThrough, true)
					.background {
						Image(nsImage: SidebarChromeFixture.picture(size: .init(width: 286, height: 420)))
							.resizable()
					},
				size: .init(width: 286, height: 420),
				appearance: appearance,
				name: "update-pill-sidebar-see-through"
			)
		}
	}

	/// In a window: the sidebar pinned on the left and on the right, and collapsed, revealed
	/// over the page as the pointer at the window's edge shows it (an open hover preview keeps
	/// it revealed the same way, which an offscreen render can do without a pointer).
	@Test(arguments: ["left", "right", "collapsed"])
	internal func window(layout: String) async throws {
		for appearance in Self.appearances {
			let view = BrowserSidebarLayout(
				isPinned: layout != "collapsed",
				width: 260
			) {
				SidebarChromeFixture.sidebar(width: 260) { Self.footer(count: 4, stage: .available) }
					.preference(key: SidebarHoverPreviewOpen.self, value: layout == "collapsed")
			} page: {
				RoundedRectangle(cornerRadius: 10)
					.fill(Color(nsColor: .textBackgroundColor))
					.padding(8)
			}
			.environment(\.sidebarEdge, layout == "right" ? .trailing : .leading)
			try await Self.write(view, size: .init(width: 720, height: 420), appearance: appearance, name: "update-pill-window-\(layout)")
		}
	}

	/// `SidebarChromeSnapshot.write`, awaiting between layout and capture, so the collapsed
	/// sidebar's reveal, which runs in a task after the edge's debounce, can finish.
	private static func write(
		_ view: some View,
		size: CGSize,
		appearance: NSAppearance.Name,
		name: String
	) async throws {
		let directory = try #require(SidebarChromeSnapshot.directory)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		window.titlebarAppearsTransparent = true
		window.titleVisibility = .hidden
		window.isReleasedWhenClosed = false
		window.appearance = NSAppearance(named: appearance)
		let host = NSHostingView(rootView: ZStack {
			BrowserChromeBackground(textured: true)
			view
		}
		.frame(width: size.width, height: size.height))
		host.safeAreaRegions = []
		host.frame = .init(origin: .zero, size: size)
		window.contentView = host
		defer { window.close() }
		SidebarChromeSnapshot.settle(host)
		try await Task.sleep(for: .milliseconds(800))
		SidebarChromeSnapshot.settle(host)
		let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: representation)
		let data = try #require(representation.representation(using: .png, properties: [:]))
		try data.write(to: directory.appending(path: "\(name)-\(appearance == .darkAqua ? "dark" : "light").png"))
	}

	/// The footer as `MainView.spaceSwitcher` composes it, with the pill before +.
	private static func footer(
		count: Int,
		stage: SidebarUpdateStage?,
		hovered: Bool = false
	) -> some View {
		let spaces = (0 ..< count).map { index in
			SidebarSpacePickerEntry(
				id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
				name: "Space \(index + 1)",
				symbol: symbols[index % symbols.count]
			)
		}
		let selectedID = spaces[0].id
		return HStack(spacing: BrowserMetrics.SpaceSwitcher.spacing) {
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
			if let stage {
				SidebarUpdateButton(stage: stage) {}
					.arxControlState(.init(isHovered: hovered ? true : nil))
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
