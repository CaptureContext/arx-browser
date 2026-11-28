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
		let fill = BrowserTheme.selectedRow.resolve(in: environment)
		let opacity: Double = BrowserMetrics.Row.seeThroughSelectedOpacity(isDark: isDark)
		#expect(abs(Double(fill.opacity) - opacity) < 0.001)
		#expect(fill.red == solid.red && fill.green == solid.green && fill.blue == solid.blue)

		// The window shows through it, and it still reads as a fill.
		#expect(opacity <= 0.6)
		#expect(opacity >= 0.3)

		let edge = BrowserTheme.selectedRowEdge.resolve(in: environment)
		#expect(abs(Double(edge.opacity) - BrowserMetrics.Row.seeThroughSelectedEdgeOpacity) < 0.001)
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
		#expect(opacities.first ?? 1 < 0.6)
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

	/// Whatever the window material leaves of the desktop under the row, the title on the
	/// see-through fill is never harder to read than on the opaque fill or on the bare chrome,
	/// whichever is worse, and the opaque fill itself passes WCAG AA.
	@Test(arguments: [false, true])
	internal func theTitleStaysReadableOverAnyDesktop(isDark: Bool) {
		let environment = Self.environment(isDark: isDark, tint: Self.clear, isSeeThrough: true)
		let fill = BrowserTheme.selectedRow.resolve(in: environment)
		let solid = Self.rgb(fill)
		let text = Self.rgb(BrowserTheme.text.resolve(in: environment))
		#expect(text.contrast(with: solid) >= 4.5)

		let alpha = Double(fill.opacity)
		for ground in stride(from: 0.0, through: 1.0, by: 0.05) {
			let bare = ChromePalette.RGB(red: ground, green: ground, blue: ground)
			let row = ChromePalette.RGB(
				red: ground * (1 - alpha) + solid.red * alpha,
				green: ground * (1 - alpha) + solid.green * alpha,
				blue: ground * (1 - alpha) + solid.blue * alpha
			)
			let floor: Double = min(text.contrast(with: bare), text.contrast(with: solid))
			#expect(text.contrast(with: row) >= floor - 0.001, "ground \(ground)")
		}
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
