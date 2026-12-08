import AppKit
@testable import AppUI
import BrowserCore
import Foundation
import SwiftUI
import Testing

/// The footer's space picker follows a swipe between spaces: each space's share of the highlight
/// comes from where the sidebar stands, not from the selection, which changes only once the swipe
/// lands (29 Nov 2026).
@MainActor
@Suite
internal struct SidebarFooterSwipeTests {
	private static let spaces: [UUID] = (0..<6).map { index in
		UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
	}

	private static func levels(
		at position: CGFloat,
		count: Int = 6
	) -> [Int: SidebarSpaceEmphasis.Level] {
		Dictionary(uniqueKeysWithValues: SidebarSpaceReveal.levels(at: position, count: count).map { ($0.index, $0.level) })
	}

	private static func isClose(
		_ lhs: CGFloat,
		_ rhs: CGFloat
	) -> Bool {
		abs(lhs - rhs) < 0.000_001
	}

	// MARK: - Shares

	@Test
	internal func atRestTheSpaceHasTheWholeHighlight() {
		let levels = Self.levels(at: 2)
		#expect(levels[2]?.weight == 1)
		#expect(levels[3]?.weight == 0)
		#expect(levels[1]?.weight == 0)
		#expect(levels.values.map(\.weight).reduce(0, +) == 1)
	}

	@Test
	internal func aThirdOfTheWayTheTwoSpacesShareIt() throws {
		let levels = Self.levels(at: 2.3)
		#expect(Self.isClose(try #require(levels[2]).weight, 0.7))
		#expect(Self.isClose(try #require(levels[3]).weight, 0.3))
		#expect(Self.isClose(levels.values.map(\.weight).reduce(0, +), 1))
	}

	@Test
	internal func landedTheNextSpaceHasAllOfIt() {
		let levels = Self.levels(at: 3)
		#expect(levels[3]?.weight == 1)
		#expect(levels[2]?.weight == 0)
	}

	/// The first and last spaces keep the highlight while the sidebar gives past them, and past
	/// the last space toward the Create a Space page.
	@Test
	internal func pastEitherEndTheEndSpaceKeepsIt() {
		let before = Self.levels(at: -0.4)
		#expect(before[0]?.weight == 1)
		#expect(before[1]?.weight == 0)

		let after = Self.levels(at: 5.6)
		#expect(after[5]?.weight == 1)
		#expect(after[4]?.weight == 0)

		#expect(Self.levels(at: 1, count: 0).isEmpty)
		#expect(Self.levels(at: 0.5, count: 1)[0]?.weight == 1)
	}

	/// Only the spaces a swipe can change are worked out: the two it stands between and the two
	/// on either side, which a dot's nudge reaches.
	@Test
	internal func onlyTheSpacesNearTheSidebarAreWorkedOut() {
		let levels = SidebarSpaceReveal.levels(at: 10.5, count: 40)
		#expect(levels.map(\.index) == Array(8...13))
	}

	// MARK: - Pushes

	/// At rest nothing morphs: every space is a dot in the middle of its cell, so the gaps are
	/// even, whichever space is selected and whatever its pushes say (DEV-1478).
	@Test(arguments: [0, 2, 5])
	internal func atRestEverySpaceIsAnEvenlySpacedDot(selected: Int) {
		let layout = SidebarSpacePickerLayout(count: 6, available: 90)
		#expect(layout.isDotted)
		#expect(layout.nudgeRoom > 0)
		#expect(!SidebarSpaceFollow.morphs(isDotted: true, isHovering: false, isBetweenSpaces: false))

		let levels = Self.levels(at: CGFloat(selected))
		for index in 0..<6 {
			let level: SidebarSpaceEmphasis.Level = levels[index] ?? .none
			let look = SidebarSpaceGlyphLook(
				isSelected: index == selected,
				isCollapsed: layout.isCollapsed(index),
				nudge: layout.nudge(index),
				weight: level.weight,
				morphs: false,
				push: level.push,
				room: layout.nudgeRoom
			)
			#expect(look.icon == 0, "space \(index)")
			#expect(look.offset == 0, "space \(index)")
			#expect(look.emphasis == (index == selected ? 1 : 0), "space \(index)")
		}
	}

	/// Between two spaces the swipe morphs them as before: every push is between the two hovered
	/// layouts' nudges, as far as the swipe has gone, so no dot jumps as the icon passes from one
	/// space to the next.
	@Test(arguments: [0.0, 0.3, 0.5, 0.85, 1.0] as [CGFloat])
	internal func betweenSpacesThePushesBlendTheTwoLayouts(fraction: CGFloat) {
		#expect(SidebarSpaceFollow.morphs(isDotted: true, isHovering: false, isBetweenSpaces: true))
		#expect(!SidebarSpaceFollow.morphs(isDotted: true, isHovering: true, isBetweenSpaces: true))
		#expect(!SidebarSpaceFollow.morphs(isDotted: false, isHovering: false, isBetweenSpaces: true))

		let from = SidebarSpacePickerLayout(count: 6, available: 90, hoveredIndex: 2)
		let to = SidebarSpacePickerLayout(count: 6, available: 90, hoveredIndex: 3)
		let levels = Self.levels(at: 2 + fraction)
		for index in 0..<6 {
			let expected: CGFloat = from.nudge(index) * (1 - fraction) + to.nudge(index) * fraction
			let push: CGFloat = levels[index]?.push ?? 0
			#expect(Self.isClose(push * from.nudgeRoom, expected), "space \(index)")
		}
	}

	/// The cells never depend on the selection, so a swipe moves no hit area.
	@Test
	internal func theCellsAreTheSameWhicheverSpaceIsSelected() {
		for available in [90, 150, 400] as [CGFloat] {
			let first = SidebarSpacePickerLayout(count: 6, available: available)
			let fourth = SidebarSpacePickerLayout(count: 6, available: available)
			#expect(first.frames == fourth.frames)
			#expect(first.isDotted == fourth.isDotted)
		}
	}

	// MARK: - The sidebar's track

	private static func driver(
		selected: Int,
		reveal: SidebarSpaceReveal
	) -> SidebarTrackDriver {
		let driver = SidebarTrackDriver(track: .init(
			spaceIndex: selected,
			pageCount: spaces.count,
			pageWidth: 240,
			libraryWidth: 400
		))
		driver.spaceIDs = spaces
		driver.reveal = reveal
		driver.handlers = .init(
			isEnabled: true,
			reduceMotion: false,
			progressChanged: { _, _ in },
			committed: { _, _ in }
		)
		return driver
	}

	private static func weights(_ reveal: SidebarSpaceReveal) -> [CGFloat?] {
		spaces.map { reveal.emphasis(of: $0).weight }
	}

	/// The fingers move the highlight with every move, and take it back when they turn round.
	@Test
	internal func theHighlightFollowsTheFingersAndComesBackWithThem() throws {
		let reveal = SidebarSpaceReveal()
		let driver = Self.driver(selected: 1, reveal: reveal)
		#expect(Self.weights(reveal) == [0, 1, 0, 0, 0, 0])

		_ = driver.begin(deltaX: -4, deltaY: 0)
		driver.move(by: -144, at: 1)
		#expect(reveal.upper == Self.spaces[2])
		let fraction: CGFloat = reveal.fraction
		#expect(fraction > 0.2 && fraction < 0.4)
		#expect(Self.isClose(try #require(reveal.emphasis(of: Self.spaces[1]).weight), 1 - fraction))
		#expect(Self.isClose(try #require(reveal.emphasis(of: Self.spaces[2]).weight), fraction))
		#expect(reveal.emphasis(of: Self.spaces[4]).weight == 0)

		// Cancelled: the fingers go back to where they came down.
		driver.move(by: 144, at: 1.2)
		#expect(Self.weights(reveal) == [0, 1, 0, 0, 0, 0])

		// And on past it, toward the space before.
		driver.move(by: 120, at: 1.4)
		#expect(reveal.emphasis(of: Self.spaces[2]).weight == 0)
		let back: CGFloat = try #require(reveal.emphasis(of: Self.spaces[0]).weight)
		#expect(back > 0 && back < 1)
		#expect(Self.isClose(try #require(reveal.emphasis(of: Self.spaces[1]).weight), 1 - back))
	}

	/// A slide across several spaces, as from a shortcut, passes the highlight through each of
	/// them and leaves none of them lit behind it.
	@Test
	internal func aSlideAcrossSeveralSpacesLeavesNothingLitBehindIt() {
		let reveal = SidebarSpaceReveal()
		for position in stride(from: 0, through: 4, by: 0.25) as StrideThrough<CGFloat> {
			reveal.show(position: position, among: Self.spaces)
			let weights = Self.weights(reveal).map { $0 ?? -1 }
			#expect(Self.isClose(weights.reduce(0, +), 1), "at \(position): \(weights)")
			#expect(weights.filter { $0 > 0 }.count <= 2, "at \(position): \(weights)")
		}
		#expect(Self.weights(reveal) == [0, 0, 0, 0, 1, 0])
		#expect(Self.spaces.map { reveal.emphasis(of: $0).push } == [0, 0, -0.5, -1, 0, 1])
	}

	/// A space the sidebar doesn't hold has no share, so its button draws the selection alone;
	/// one that's removed loses its share, and a view that still holds it follows it back.
	@Test
	internal func aSpaceTheSidebarDoesNotHoldHasNoShare() {
		let reveal = SidebarSpaceReveal()
		let stranger = reveal.emphasis(of: UUID())
		reveal.show(position: 1, among: Self.spaces)
		#expect(stranger.weight == nil)

		let last = reveal.emphasis(of: Self.spaces[5])
		#expect(last.weight == 0)
		reveal.show(position: 1, among: Array(Self.spaces.dropLast()))
		#expect(last.weight == nil)
		reveal.show(position: 5, among: Self.spaces)
		#expect(last.weight == 1)
	}

	// MARK: - What a space draws

	/// Without the sidebar's word a space draws the selection, as before.
	@Test
	internal func withoutTheSidebarASpaceDrawsTheSelection() {
		let selected = SidebarSpaceGlyphLook(isSelected: true, isCollapsed: false, nudge: 0, weight: nil, morphs: false, push: 0, room: 9)
		#expect(selected == .init(icon: 1, emphasis: 1, offset: 0))

		let dot = SidebarSpaceGlyphLook(isSelected: false, isCollapsed: true, nudge: -4.5, weight: nil, morphs: false, push: 0, room: 9)
		#expect(dot == .init(icon: 0, emphasis: 0, offset: -4.5))
	}

	/// Among icons only how strongly a space is drawn follows the swipe.
	@Test
	internal func amongIconsOnlyTheEmphasisFollows() {
		let look = SidebarSpaceGlyphLook(isSelected: true, isCollapsed: false, nudge: 0, weight: 0.7, morphs: false, push: 0, room: 0)
		#expect(look == .init(icon: 1, emphasis: 0.7, offset: 0))
	}

	/// Among dots a space is an icon as far as its share goes, and is pushed as far as its
	/// neighbours' shares say.
	@Test
	internal func amongDotsASpaceTurnsIntoItsIconWithItsShare() {
		let look = SidebarSpaceGlyphLook(isSelected: false, isCollapsed: true, nudge: 9, weight: 0.3, morphs: true, push: 0.7, room: 9)
		#expect(look.icon == 0.3)
		#expect(look.emphasis == 0.3)
		#expect(Self.isClose(look.offset, 6.3))
	}

	/// A hovered space is the icon whatever the swipe says: the layout decides, and only the
	/// emphasis follows.
	@Test
	internal func aHoveredSpaceStaysTheIcon() {
		let hovered = SidebarSpaceGlyphLook(isSelected: false, isCollapsed: false, nudge: 0, weight: 0, morphs: false, push: 0, room: 9)
		#expect(hovered == .init(icon: 1, emphasis: 0, offset: 0))

		let selected = SidebarSpaceGlyphLook(isSelected: true, isCollapsed: true, nudge: 9, weight: 1, morphs: false, push: 0, room: 9)
		#expect(selected == .init(icon: 0, emphasis: 1, offset: 9))
	}

	/// When the swipe lands and the selection catches up, the follow stops morphing and what's
	/// drawn is the resting row: the same dots, emphasis and offsets as without a swipe.
	@Test(arguments: [90, 400] as [CGFloat])
	internal func theSelectionLandingSettlesIntoTheRestingRow(available: CGFloat) {
		let layout = SidebarSpacePickerLayout(count: 6, available: available)
		let levels = Self.levels(at: 3)
		let morphs = SidebarSpaceFollow.morphs(isDotted: layout.isDotted, isHovering: false, isBetweenSpaces: false)
		for index in 0..<6 {
			let level: SidebarSpaceEmphasis.Level = levels[index] ?? .none
			let followed = SidebarSpaceGlyphLook(
				isSelected: index == 2,
				isCollapsed: layout.isCollapsed(index),
				nudge: layout.nudge(index),
				weight: level.weight,
				morphs: morphs,
				push: level.push,
				room: layout.nudgeRoom
			)
			let landed = SidebarSpaceGlyphLook(
				isSelected: index == 3,
				isCollapsed: layout.isCollapsed(index),
				nudge: layout.nudge(index),
				weight: nil,
				morphs: false,
				push: 0,
				room: layout.nudgeRoom
			)
			#expect(followed.icon == landed.icon, "space \(index)")
			#expect(followed.emphasis == landed.emphasis, "space \(index)")
			#expect(Self.isClose(followed.offset, landed.offset), "space \(index)")
		}
	}
}

#if DEBUG
// Bodies are counted only in Debug builds.

/// A frame of a swipe between spaces runs only the icons or dots of the spaces whose share of
/// the highlight changed: neither the picker, its layout, any space's button nor the pager.
@MainActor
@Suite(
	.serialized,
	.renderTurn,
	.enabled(if: !NSScreen.screens.isEmpty, "Needs a window server to lay out views")
)
internal struct SidebarFooterSwipeRenderCountTests {
	private static let frames: Int = 30

	/// Among icons: the two spaces the sidebar stands between, once a frame each.
	@Test
	internal func amongIconsAFrameRunsTheTwoSpacesItMovesBetween() throws {
		let footer = HostedFooter(spaceCount: 3, selected: 1)
		defer { footer.close() }
		#expect(footer.rendersIcons)

		let counts = try footer.swiping(frames: Self.frames)
		#expect(counts.views[.pager] == nil, "\(counts.views)")
		#expect(counts.bodies["SidebarSpacePicker"] == nil, "\(counts.bodies)")
		#expect(counts.bodies["SidebarSpaceButton"] == nil, "\(counts.bodies)")
		let glyphs: Int = counts.bodies["SidebarSpaceGlyph"] ?? 0
		#expect(glyphs >= Self.frames, "the footer didn't follow: \(counts.bodies)")
		#expect(glyphs <= 2 * Self.frames, "\(counts.bodies)")
	}

	/// Among dots: those two and the two dots on either side that make room for the icon.
	@Test
	internal func amongDotsAFrameRunsTheSpacesTheIconReaches() throws {
		let footer = HostedFooter(spaceCount: 12, selected: 5)
		defer { footer.close() }
		#expect(!footer.rendersIcons)

		let counts = try footer.swiping(frames: Self.frames)
		#expect(counts.views[.pager] == nil, "\(counts.views)")
		#expect(counts.bodies["SidebarSpacePicker"] == nil, "\(counts.bodies)")
		#expect(counts.bodies["SidebarSpaceButton"] == nil, "\(counts.bodies)")
		let glyphs: Int = counts.bodies["SidebarSpaceGlyph"] ?? 0
		#expect(glyphs >= Self.frames, "the footer didn't follow: \(counts.bodies)")
		#expect(glyphs <= 6 * Self.frames, "\(counts.bodies)")
	}

	/// Among dots with room to spare nothing is nudged, so again only the two.
	@Test
	internal func amongRoomyDotsAFrameRunsTheTwoSpacesItMovesBetween() throws {
		let footer = HostedFooter(spaceCount: 7, selected: 3)
		defer { footer.close() }
		#expect(!footer.rendersIcons)

		let counts = try footer.swiping(frames: Self.frames)
		#expect(counts.bodies["SidebarSpacePicker"] == nil, "\(counts.bodies)")
		#expect(counts.bodies["SidebarSpaceButton"] == nil, "\(counts.bodies)")
		let glyphs: Int = counts.bodies["SidebarSpaceGlyph"] ?? 0
		#expect(glyphs >= Self.frames, "the footer didn't follow: \(counts.bodies)")
		#expect(glyphs <= 2 * Self.frames, "\(counts.bodies)")
	}

	/// The swipe lands and the selection changes: the picker runs once more for it, as it did
	/// before, and that's all the swipe cost above the icons.
	@Test
	internal func theSelectionLandingRunsThePickerOnce() throws {
		let footer = HostedFooter(spaceCount: 3, selected: 1)
		defer { footer.close() }
		_ = try footer.swiping(frames: Self.frames)

		let counts = footer.recording { $0.selected = 2 }
		#expect((counts.bodies["SidebarSpacePicker"] ?? 0) <= 2, "\(counts.bodies)")
	}
}

@MainActor
@Observable
private final class FooterInputs {
	internal let spaces: [SidebarSpace]
	internal var selected: Int

	internal init(
		spaceCount: Int,
		selected: Int
	) {
		self.spaces = (0..<spaceCount).map { index in
			SidebarSpace(
				id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
				name: "Space \(index)",
				favorites: [],
				savedItems: [],
				unpinnedTabs: [],
				selectedID: nil,
				url: nil
			)
		}
		self.selected = selected
	}
}

/// The pager with the footer the window gives it: the Library button, the spaces and +.
private struct FooterRoot: View {
	internal let inputs: FooterInputs
	internal let reveal: SidebarSpaceReveal

	internal var body: some View {
		let selectedID: UUID = inputs.spaces[inputs.selected].id
		SidebarPager(
			spaces: inputs.spaces.map(\.summary),
			selectedSpaceID: selectedID,
			space: { [inputs] id in inputs.spaces.first { $0.id == id } },
			reveal: reveal,
			onSelectSpace: { _ in },
			onAction: { _, _ in },
			onCopyURL: {}
		) {
			SidebarFooterSwipeFixture.footer(
				spaces: inputs.spaces.map { .init(id: $0.id, name: $0.name, symbol: "star") },
				selectedID: selectedID
			)
		} libraryPanel: {
			EmptyView()
		}
		.environment(\.sidebarWidths, .init(base: HostedFooter.size.width, expanded: HostedFooter.size.width))
	}
}

@MainActor
private final class HostedFooter {
	internal static let size: CGSize = .init(width: 260, height: 400)

	private let inputs: FooterInputs
	private let reveal: SidebarSpaceReveal
	private let window: NSWindow
	private let host: NSHostingView<FooterRoot>

	internal init(
		spaceCount: Int,
		selected: Int
	) {
		self.inputs = .init(spaceCount: spaceCount, selected: selected)
		self.reveal = .init()
		self.host = NSHostingView(rootView: FooterRoot(inputs: inputs, reveal: reveal))
		host.frame = CGRect(origin: .zero, size: Self.size)

		// Never shown: the window only gives the hosting view somewhere to lay out.
		self.window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: Self.size),
			styleMask: [.borderless],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		settle()
	}

	/// Whether the footer has room for every space's icon.
	internal var rendersIcons: Bool {
		// The picker has the footer's width less the Library button, + and the gaps around them.
		SidebarFooterSwipeFixture.isIcons(count: inputs.spaces.count, footerWidth: Self.size.width)
	}

	internal func close() {
		window.close()
	}

	/// Fingers take the sidebar from the selected space most of the way to the next, a frame at
	/// a time, and hold it there.
	internal func swiping(frames: Int) throws -> (bodies: [String: Int], views: [SidebarRenderTrace.Subject: Int]) {
		let driver = try #require(SidebarTrackView.driver(in: window))
		#expect(driver.begin(deltaX: -4, deltaY: 0))
		driver.move(by: -4, at: 1)
		settle()

		RenderTrace.startRecording()
		SidebarRenderTrace.startRecording()
		defer {
			RenderTrace.stopRecording()
			SidebarRenderTrace.stopRecording()
		}
		let before: CGFloat = reveal.fraction
		for frame in 1...frames {
			driver.move(by: -8, at: 1 + Double(frame) / 120)
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.01))
		}
		#expect(reveal.upper == inputs.spaces[inputs.selected + 1].id)
		#expect(reveal.fraction > before + 0.2)
		return (RenderTrace.counts ?? [:], SidebarRenderTrace.views ?? [:])
	}

	internal func recording(_ change: (FooterInputs) -> Void) -> (bodies: [String: Int], views: [SidebarRenderTrace.Subject: Int]) {
		RenderTrace.startRecording()
		SidebarRenderTrace.startRecording()
		defer {
			RenderTrace.stopRecording()
			SidebarRenderTrace.stopRecording()
		}
		change(inputs)
		settle()
		return (RenderTrace.counts ?? [:], SidebarRenderTrace.views ?? [:])
	}

	private func settle() {
		for _ in 0..<8 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.02))
		}
	}
}
#endif

/// The sidebar footer as the window composes it, for the tests that swipe it and draw it.
@MainActor
internal enum SidebarFooterSwipeFixture {
	internal static let horizontalPadding: CGFloat = 14

	internal static func footer(
		spaces: [SidebarSpacePickerEntry],
		selectedID: UUID
	) -> some View {
		HStack(spacing: BrowserMetrics.SpaceSwitcher.spacing) {
			SidebarLibraryButton(isOpen: false, title: "Library", shortcut: []) {}
			SidebarSpacePicker(
				spaces: spaces,
				selectedID: selectedID,
				canReorder: true,
				onMove: { _, _ in }
			) { space, state in
				SidebarSpaceButton(
					spaceID: space.id,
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
		.padding(.horizontal, horizontalPadding)
		.frame(height: BrowserMetrics.SpaceSwitcher.height)
	}

	/// Whether a footer this wide shows every one of `count` spaces as an icon.
	internal static func isIcons(
		count: Int,
		footerWidth: CGFloat
	) -> Bool {
		let buttons: CGFloat = 2 * (BrowserMetrics.SpaceSwitcher.buttonSize + BrowserMetrics.SpaceSwitcher.spacing)
		let picker: CGFloat = footerWidth - 2 * horizontalPadding - buttons
		let layout = SidebarSpacePickerLayout(
			count: count,
			available: picker - 2 * BrowserMetrics.SpaceSwitcher.edgeInset
		)
		return !layout.isDotted
	}
}

/// The footer at several points of a swipe from one space to the next, among icons and among
/// dots, when `ARX_DESIGN_SNAPSHOTS` names a directory. The selection stays the space the swipe
/// set out from throughout, as it does in the window until the swipe lands.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: SidebarChromeSnapshot.directory != nil)
)
internal struct SidebarFooterSwipeSnapshotTests {
	private static let symbols: [String] = [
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

	private static let fractions: [CGFloat] = [0, 0.15, 0.3, 0.5, 0.7, 0.85, 1]

	/// Four spaces are icons; ten are dots with room to spare; sixteen in a narrow sidebar are
	/// dots so close that the ones beside the icon are nudged aside.
	@Test(arguments: [4, 10, 16], [NSAppearance.Name.aqua, .darkAqua])
	internal func footerAlongASwipe(
		count: Int,
		appearance: NSAppearance.Name
	) throws {
		let width: CGFloat = count == 16 ? 240 : 322
		let from: Int = count == 4 ? 1 : 4
		let kind: String = SidebarFooterSwipeFixture.isIcons(count: count, footerWidth: width) ? "icons" : "dots"
		try SidebarChromeSnapshot.write(
			VStack(alignment: .leading, spacing: 0) {
				ForEach(Self.fractions, id: \.self) { fraction in
					Self.row(count: count, from: from, fraction: fraction, width: width)
				}

				// What the window shows once the swipe has landed and the selection has changed,
				// with nothing to follow: the same as the last row.
				Self.row(count: count, from: from + 1, fraction: nil, width: width)
			},
			size: .init(width: width + 96, height: CGFloat(Self.fractions.count + 1) * 44),
			appearance: appearance,
			name: "footer-swipe-\(kind)-\(count)-spaces"
		)
	}

	private static func row(
		count: Int,
		from: Int,
		fraction: CGFloat?,
		width: CGFloat
	) -> some View {
		let spaces = (0 ..< count).map { index in
			SidebarSpacePickerEntry(
				id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
				name: "Space \(index + 1)",
				symbol: symbols[index % symbols.count]
			)
		}
		let reveal: SidebarSpaceReveal? = fraction.map { fraction in
			let reveal = SidebarSpaceReveal()
			reveal.show(position: CGFloat(from) + fraction, among: spaces.map(\.id))
			return reveal
		}
		return HStack(spacing: 0) {
			Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "landed")
				.font(.system(size: 11).monospacedDigit())
				.foregroundStyle(BrowserTheme.secondary)
				.frame(width: 96, alignment: .center)
			SidebarFooterSwipeFixture.footer(spaces: spaces, selectedID: spaces[from].id)
				.environment(\.sidebarSpaceReveal, reveal)
				.frame(width: width)
		}
		.frame(height: 44)
	}
}
