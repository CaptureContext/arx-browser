import AppKit
@testable import AppUI
import BrowserCore
import Foundation
import SwiftUI
import Testing

/// Which background a space's card takes on the Library's Spaces page (DEV-1411): the window
/// material alone at intensity 0, the tint as solid as the docked sidebar has it, and a solid
/// card wherever the window's chrome is solid.
@Suite
internal struct SpaceCardBackgroundTests {
	private static func background(
		intensity: Double,
		isDark: Bool = true,
		isTranslucent: Bool = true,
		isFullScreen: Bool = false,
		reduceTransparency: Bool = false,
		increaseContrast: Bool = false,
		isPrivate: Bool = false
	) -> SpaceCardBackground {
		.init(
			intensity: intensity,
			isDark: isDark,
			isTranslucent: isTranslucent,
			isFullScreen: isFullScreen,
			reduceTransparency: reduceTransparency,
			increaseContrast: increaseContrast,
			isPrivate: isPrivate
		)
	}

	@Test
	internal func aSpaceAtIntensityZeroShowsOnlyTheWindowMaterial() {
		let card = Self.background(intensity: 0)
		#expect(card.colorOpacity == 0)
		#expect(card.showsMaterial)
	}

	@Test(arguments: [true, false])
	internal func theMaterialIsTheCardsOwnLightOrDark(_ isDark: Bool) {
		#expect(Self.background(intensity: 0, isDark: isDark).isDark == isDark)
	}

	@Test(arguments: [0.05, 0.2, 0.3, 0.45])
	internal func aTintIsAsSolidAsTheDockedSidebarHasIt(_ intensity: Double) {
		let card = Self.background(intensity: intensity)
		let sidebar: Double = TranslucentChrome.opacity(
			intensity: intensity,
			isEnabled: true,
			reduceTransparency: false,
			increaseContrast: false
		)
		#expect(card.colorOpacity == sidebar)
		#expect(card.colorOpacity > 0)
		#expect(card.colorOpacity < 1)
		#expect(card.showsMaterial)
	}

	@Test
	internal func aStrongTintIsSolidAndDrawsNoMaterial() {
		let card = Self.background(intensity: TranslucentChrome.solidIntensity)
		#expect(card.colorOpacity == 1)
		#expect(!card.showsMaterial)
	}

	@Test
	internal func fullScreenIsSolid() {
		#expect(!Self.background(intensity: 0, isFullScreen: true).showsMaterial)
	}

	@Test
	internal func reduceTransparencyIsSolid() {
		#expect(!Self.background(intensity: 0, reduceTransparency: true).showsMaterial)
	}

	@Test
	internal func increaseContrastIsSolid() {
		#expect(!Self.background(intensity: 0, increaseContrast: true).showsMaterial)
	}

	@Test
	internal func withoutSeeThroughChromeItIsSolid() {
		#expect(!Self.background(intensity: 0, isTranslucent: false).showsMaterial)
	}

	@Test
	internal func aPrivateWindowKeepsItsFloor() {
		let card = Self.background(intensity: 0, isPrivate: true)
		#expect(card.colorOpacity == TranslucentChrome.privateMinimumOpacity)
		#expect(card.showsMaterial)
	}

	@Test
	internal func aSeeThroughCardKeepsAStrongerEdge() {
		#expect(Self.background(intensity: 0).edgeOpacity == SpaceCardBackground.seeThroughEdgeOpacity)
		#expect(Self.background(intensity: 0, isFullScreen: true).edgeOpacity == SpaceCardBackground.edgeOpacity)
		#expect(SpaceCardBackground.seeThroughEdgeOpacity > SpaceCardBackground.edgeOpacity)
	}

	// MARK: - The shared material's outline

	private static let ids: [UUID] = (1...4).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }

	@Test
	internal func theMaterialIsClippedToTheCardsThatShowIt() {
		// The first and third of four cards show the material.
		let origins = SpaceCardOrigins(
			of: [Self.ids[0], Self.ids[2]],
			displayed: Self.ids,
			columnWidth: 300,
			spacing: 12
		)
		#expect(origins.values == [0, 624])

		let shape = SpaceCardsShape(origins: origins, columnWidth: 300, cornerRadius: 14)
		let path = shape.path(in: .init(x: 0, y: 0, width: 1_236, height: 500))
		#expect(path.contains(.init(x: 150, y: 250)))
		#expect(path.contains(.init(x: 774, y: 250)))

		// The second card, the gaps and a card's rounded corner show none.
		#expect(!path.contains(.init(x: 462, y: 250)))
		#expect(!path.contains(.init(x: 306, y: 250)))
		#expect(!path.contains(.init(x: 1, y: 1)))
	}

	@Test
	internal func aCardSlidingAsideTakesItsMaterialAlong() throws {
		// The first card is dragged to the third place: the others move one place back.
		var reorder = try #require(SidebarSpaceReorder(id: Self.ids[0], in: Self.ids))
		reorder.track(slot: 2, count: Self.ids.count)
		let showing: [UUID] = Self.ids.filter { $0 != reorder.id }
		let before = SpaceCardOrigins(of: showing, displayed: Self.ids, columnWidth: 300, spacing: 12)
		let after = SpaceCardOrigins(of: showing, displayed: reorder.order(Self.ids), columnWidth: 300, spacing: 12)
		#expect(before.values == [312, 624, 936])
		#expect(after.values == [0, 312, 936])

		// Halfway through the slide, each card's material is halfway too.
		var step = after - before
		step.scale(by: 0.5)
		#expect((before + step).values == [156, 468, 936])
	}

	@Test
	internal func aCardThatComesOrGoesNeverMovesAnothersMaterial() {
		let two = SpaceCardOrigins(values: [0, 312])
		let three = SpaceCardOrigins(values: [0, 312, 624])
		#expect((two - three).values == two.values)
		#expect((three + .zero).values == three.values)
		#expect((SpaceCardOrigins.zero + three).values == three.values)
	}
}

/// Writes before and after pictures of the Library's Spaces page (DEV-1411) when
/// `ARX_DESIGN_SNAPSHOTS` names a directory. A behind-window blur can't be drawn offscreen, so
/// the window stands over a striped backdrop blurred as the system would blur a desktop, and the
/// cards' shared material is left out: what shows through a card is that stand-in.
@MainActor
@Suite(
	.renderTurn,
	.enabled(if: SidebarChromeSnapshot.directory != nil)
)
internal struct SpaceCardsSnapshotTests {
	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	internal func solidCardsBefore(_ appearance: NSAppearance.Name) throws {
		try SidebarChromeSnapshot.write(
			Self.page(chromeIsTranslucent: false, isDark: appearance == .darkAqua),
			size: Self.size,
			appearance: appearance,
			name: "space-cards-before"
		)
	}

	@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
	internal func cardsAsTheirSidebarsAfter(_ appearance: NSAppearance.Name) throws {
		try SidebarChromeSnapshot.write(
			Self.page(chromeIsTranslucent: true, isDark: appearance == .darkAqua),
			size: Self.size,
			appearance: appearance,
			name: "space-cards-after"
		)
	}

	private static let size: CGSize = .init(width: 1_320, height: 620)

	private static let samples: [(name: String, override: AppearanceOverride)] = [
		("Intensity 0", .init(tintIntensity: 0)),
		("Intensity 0.1", .init(tintHue: 280, tintIntensity: 0.1)),
		("Intensity 0.3", .init(tintHue: 20, tintIntensity: 0.3)),
		("Intensity 0.6", .init(tintHue: 150, tintIntensity: 0.6)),
		("Other theme, 0", .init(theme: nil, tintIntensity: 0)),
	]

	private static func id(_ index: Int) -> UUID {
		UUID(uuidString: "00000000-0000-0000-0000-0000000000\(String(format: "%02d", index + 10))")!
	}

	private static func page(
		chromeIsTranslucent: Bool,
		isDark: Bool
	) -> some View {
		let spaces: [SidebarSpace] = samples.indices.map { index in
			SidebarSpace(
				id: id(index),
				name: samples[index].name,
				favorites: [],
				savedItems: (0..<3).map { SidebarItem(id: .tab(id(index * 10 + $0 + 20)), title: "Pinned \($0 + 1)") },
				unpinnedTabs: (0..<4).map {
					SidebarItem(id: .tab(id(index * 10 + $0 + 25)), title: "Tab \($0 + 1)", isPinned: false)
				},
				selectedID: nil,
				url: nil
			)
		}

		// The last card wears the other of light and dark, so both materials are in one row.
		let overrides: [UUID: AppearanceOverride] = Dictionary(uniqueKeysWithValues: samples.indices.map { index in
			var override = samples[index].override
			if index == samples.count - 1 { override.theme = isDark ? .light : .dark }
			return (id(index), override)
		})
		return ZStack {
			// The desktop behind the window, as the behind-window blur shows it.
			backdrop
				.blur(radius: 20, opaque: true)
				.overlay { Color(nsColor: .underPageBackgroundColor).opacity(isDark ? 0.55 : 0.5) }

			// The window's own chrome, with a selected space at intensity 0, as in the report.
			BrowserChromeBackground(textured: true, isTranslucent: true)
				.environment(\.browserChromeTint, .init(hue: 240, intensity: 0))
			SidebarSpacesOverview(
				spaces: spaces,
				chromeIsTranslucent: chromeIsTranslucent,
				spaceMenu: { _ in AnyView(EmptyView()) },
				appearance: { overrides[$0] ?? .init() },
				globalAppearance: .init(tint: .init(hue: 240, intensity: 0), grain: .init()),
				globalColorScheme: isDark ? .dark : .light,
				profileMenu: { _ in AnyView(EmptyView()) },
				onAction: { _, _ in },
				onChangeIcon: { _, _ in },
				onMoveSpace: { _, _ in }
			)
		}
		.environment(\.browserChromeBlursBehindWindow, false)
	}

	/// Broad diagonal stripes, so the blur keeps their colors apart.
	private static var backdrop: some View {
		Canvas { context, size in
			let colors: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .black, .white]
			let band: CGFloat = 90
			var x: CGFloat = -size.height
			var index = 0
			while x < size.width + size.height {
				var path = Path()
				path.move(to: .init(x: x, y: 0))
				path.addLine(to: .init(x: x + band, y: 0))
				path.addLine(to: .init(x: x + band + size.height, y: size.height))
				path.addLine(to: .init(x: x + size.height, y: size.height))
				path.closeSubpath()
				context.fill(path, with: .color(colors[index % colors.count]))
				x += band
				index += 1
			}
		}
	}
}
