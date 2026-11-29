@testable import AppUI
import BrowserCore
import SwiftUI
import Testing

/// The selected tab's fill is opaque over solid chrome, so the chrome's grain never shows through
/// it, and partly see-through over see-through chrome, so the window does (DEV-1390).
@MainActor
internal struct SelectedRowFillTests {
	@Test(arguments: [false, true])
	internal func theSelectedRowIsOpaque(isDark: Bool) {
		let fill = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: isDark, tint: .default))
		#expect(fill.opacity == 1)
	}

	@Test(arguments: [false, true])
	internal func itReadsAsTheTranslucentSelectionOverTheSidebar(isDark: Bool) {
		let environment = Self.environment(isDark: isDark, tint: .default)
		let fill = BrowserTheme.selectedRow.resolve(in: environment)
		let selection = BrowserTheme.selection.resolve(in: environment)
		let palette = ChromePalette(tint: .default, surface: .sidebar, isDark: isDark)
		let base = (palette.top.red + palette.bottom.red) / 2
		let expected = base * (1 - Double(selection.opacity)) + Double(selection.red) * Double(selection.opacity)
		#expect(abs(Double(fill.red) - expected) < 0.002)
		// Lighter than the sidebar, as the selected row always was.
		#expect(Double(fill.red) > base)
	}

	@Test
	internal func itFollowsTheSpacesTint() {
		let neutral = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: true, tint: .default))
		let tinted = BrowserTheme.selectedRow.resolve(
			in: Self.environment(isDark: true, tint: .init(hue: 20, intensity: 1))
		)
		#expect(neutral != tinted)
	}

	// MARK: - See-through chrome (DEV-1390)

	@Test(arguments: [false, true])
	internal func overSeeThroughChromeWithoutColorItIsPartlySeeThrough(isDark: Bool) {
		let environment = Self.environment(isDark: isDark, tint: Self.clear, isSeeThrough: true)
		#expect(environment.browserChromeSeeThroughShare == 1)

		let solid = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: isDark, tint: Self.clear))
		let row = BrowserTheme.selectedRow.resolve(in: environment)
		let tile = BrowserTheme.selectedFavorite.resolve(in: environment)
		#expect(abs(Double(row.opacity) - BrowserMetrics.Row.seeThroughSelectedOpacity(isDark: isDark)) < 0.001)
		#expect(abs(Double(tile.opacity) - BrowserMetrics.Row.seeThroughSelectedTileOpacity(isDark: isDark)) < 0.001)

		// The window shows through both, and each still reads as a fill.
		for opacity in [row.opacity, tile.opacity] {
			#expect(opacity <= 0.65)
			#expect(opacity >= 0.25)
		}

		// The tile keeps the opaque fill's color.
		#expect(tile.red == solid.red && tile.green == solid.green && tile.blue == solid.blue)

		let edge = BrowserTheme.selectedRowEdge.resolve(in: environment)
		#expect(abs(Double(edge.opacity) - BrowserMetrics.Row.seeThroughSelectedEdgeOpacity(isDark: isDark)) < 0.001)
	}

	/// 29 Nov 2026: in dark a selected row is darker than the opaque fill's grey, so it parts
	/// from the chrome, and the open favorite is thinner than a row. Light has one fill for both.
	@Test
	internal func inDarkARowIsDarkerAndATileIsThinner() {
		let dark = Self.environment(isDark: true, tint: Self.clear, isSeeThrough: true)
		let solid = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: true, tint: Self.clear))
		let row = BrowserTheme.selectedRow.resolve(in: dark)
		let tile = BrowserTheme.selectedFavorite.resolve(in: dark)
		let kept = Float(1 - BrowserMetrics.Row.seeThroughSelectedDarkening)
		#expect(abs(row.red - solid.red * kept) < 0.001)
		#expect(row.red < solid.red && row.green < solid.green && row.blue < solid.blue)
		#expect(tile.opacity < row.opacity)

		let light = Self.environment(isDark: false, tint: Self.clear, isSeeThrough: true)
		#expect(BrowserTheme.selectedRow.resolve(in: light) == BrowserTheme.selectedFavorite.resolve(in: light))
	}

	/// The docked sidebar says it's see-through whenever the feature is on, but the chrome under
	/// it is solid in each of these, and the fill is today's opaque one, exactly.
	@Test(arguments: [false, true])
	internal func solidChromeKeepsTheOpaqueFill(isDark: Bool) {
		let solid = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: isDark, tint: Self.clear))
		#expect(solid.opacity == 1)

		var fullScreen = Self.environment(isDark: isDark, tint: Self.clear, isSeeThrough: true)
		fullScreen.browserWindowIsFullScreen = true
		#expect(fullScreen.browserChromeSeeThroughShare == 0)
		#expect(BrowserTheme.selectedRow.resolve(in: fullScreen) == solid)
		#expect(BrowserTheme.selectedFavorite.resolve(in: fullScreen) == solid)
		#expect(BrowserTheme.selectedRowEdge.resolve(in: fullScreen).opacity == 0)

		// Reduce Transparency and Increase Contrast can't be set on an environment from here.
		#expect(Self.share(reduceTransparency: true) == 0)
		#expect(Self.share(increaseContrast: true) == 0)
		#expect(Self.share(isFullScreen: true) == 0)
		#expect(Self.share(isSeeThrough: false) == 0)
		#expect(Self.share() == 1)

		// A floating sidebar, a panel, Little Arx and a preview never say they're see-through.
		let floating = Self.environment(isDark: isDark, tint: Self.clear)
		#expect(floating.browserChromeSeeThroughShare == 0)
		#expect(BrowserTheme.selectedRowEdge.resolve(in: floating).opacity == 0)
	}

	/// A tint strong enough to make the see-through chrome solid has the opaque fill too.
	@Test(arguments: [false, true])
	internal func aSolidTintKeepsTheOpaqueFill(isDark: Bool) {
		let tint = ChromeTint(hue: 20, intensity: TranslucentChrome.solidIntensity)
		let solid = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: isDark, tint: tint))
		let seeThrough = Self.environment(isDark: isDark, tint: tint, isSeeThrough: true)
		#expect(seeThrough.browserChromeSeeThroughShare == 0)
		#expect(BrowserTheme.selectedRow.resolve(in: seeThrough) == solid)
		#expect(BrowserTheme.selectedFavorite.resolve(in: seeThrough) == solid)
	}

	/// Between no color and a solid tint the fill grows more solid with the chrome, never less.
	@Test(arguments: [false, true])
	internal func theFillGrowsSolidWithTheChrome(isDark: Bool) {
		let intensities: [Double] = Array(stride(from: 0.0, to: TranslucentChrome.solidIntensity, by: 0.05))
		+ [TranslucentChrome.solidIntensity]
		let opacities: [Float] = intensities.map { intensity in
			BrowserTheme.selectedRow
				.resolve(in: Self.environment(isDark: isDark, tint: .init(hue: 20, intensity: intensity), isSeeThrough: true))
				.opacity
		}
		#expect(zip(opacities, opacities.dropFirst()).allSatisfy { $0 <= $1 })
		#expect(opacities.first ?? 1 <= 0.65)
		#expect(abs((opacities.last ?? 0) - 1) < 0.001)
	}

	/// A private window keeps its near-black layer, and a matched site's color lies thin over
	/// the material: the fill follows each.
	@Test
	internal func itFollowsAPrivateWindowAndAMatchedSite() {
		var privateWindow = Self.environment(isDark: true, tint: Self.clear, isSeeThrough: true)
		privateWindow.browserChromeIsPrivate = true
		#expect(abs(privateWindow.browserChromeSeeThroughShare - (1 - TranslucentChrome.privateMinimumOpacity)) < 0.001)

		var matchedSite = Self.environment(isDark: true, tint: .init(hue: 20, intensity: 1), isSeeThrough: true)
		matchedSite.browserChromeSiteColor = .init(red: 0.1, green: 0.3, blue: 0.6)
		#expect(abs(matchedSite.browserChromeSeeThroughShare - (1 - WindowMaterials.defaultSiteColorOpacity)) < 0.001)
	}

	/// Whatever the window material leaves of the desktop under it, the title on a see-through
	/// row, or the icon on a see-through tile, is never harder to read than on the opaque fill
	/// or on the bare chrome, whichever is worse, and the opaque fill itself passes WCAG AA.
	@Test(arguments: [false, true])
	internal func theTitleStaysReadableOverAnyDesktop(isDark: Bool) {
		let environment = Self.environment(isDark: isDark, tint: Self.clear, isSeeThrough: true)
		let solid = Self.rgb(BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: isDark, tint: Self.clear)))
		let text = Self.rgb(BrowserTheme.text.resolve(in: environment))
		#expect(text.contrast(with: solid) >= 4.5)

		for fill in [BrowserTheme.selectedRow.resolve(in: environment), BrowserTheme.selectedFavorite.resolve(in: environment)] {
			let color = Self.rgb(fill)
			let alpha = Double(fill.opacity)
			for ground in stride(from: 0.0, through: 1.0, by: 0.05) {
				let bare = ChromePalette.RGB(red: ground, green: ground, blue: ground)
				let row = ChromePalette.RGB(
					red: ground * (1 - alpha) + color.red * alpha,
					green: ground * (1 - alpha) + color.green * alpha,
					blue: ground * (1 - alpha) + color.blue * alpha
				)
				let floor: Double = min(text.contrast(with: bare), text.contrast(with: solid))
				#expect(text.contrast(with: row) >= floor - 0.001, "ground \(ground)")
			}
		}
	}

	/// Over the pale ground of Max's screenshot (about 0.28 grey under the dark material) a dark
	/// selected row is clearly darker than the chrome around it.
	@Test
	internal func aDarkRowPartsFromAPaleGround() {
		let fill = BrowserTheme.selectedRow.resolve(in: Self.environment(isDark: true, tint: Self.clear, isSeeThrough: true))
		let ground: Double = 0.28
		let row: Double = ground * (1 - Double(fill.opacity)) + Double(fill.red) * Double(fill.opacity)
		#expect(ground - row >= 0.07)
	}

	private static let clear: ChromeTint = .init(hue: 20, intensity: 0)

	private static func share(
		isSeeThrough: Bool = true,
		isFullScreen: Bool = false,
		reduceTransparency: Bool = false,
		increaseContrast: Bool = false
	) -> Double {
		BrowserChromeSeeThrough.share(
			isSeeThrough: isSeeThrough,
			isFullScreen: isFullScreen,
			reduceTransparency: reduceTransparency,
			increaseContrast: increaseContrast,
			intensity: 0,
			isPrivate: false,
			siteColorOpacity: nil
		)
	}

	private static func rgb(_ color: Color.Resolved) -> ChromePalette.RGB {
		.init(red: Double(color.red), green: Double(color.green), blue: Double(color.blue))
	}

	private static func environment(
		isDark: Bool,
		tint: ChromeTint,
		isSeeThrough: Bool = false
	) -> EnvironmentValues {
		var environment = EnvironmentValues()
		environment.colorScheme = isDark ? .dark : .light
		environment.browserChromeTint = tint
		environment.browserChromeIsSeeThrough = isSeeThrough
		return environment
	}
}
