import BrowserCore
import Testing

/// A private window is dark and neutral whatever the app-wide appearance, and near black
/// (25 Nov 2026).
internal struct PrivateWindowAppearanceTests {
	@Test(arguments: [ChromeTint.default, ChromeTint(hue: 200, intensity: 1)])
	internal func aPrivateWindowIsDarkNeutralAndPlainOverAnyAppearance(tint: ChromeTint) {
		let global = ChromeAppearance(
			tint: tint,
			grain: .init(isEnabled: true, intensity: 0.3, size: 2),
			gradient: .init(stops: [.init(hue: 120, intensity: 1)]),
			matchesSite: true
		)
		let resolved = AppearanceOverride.privateWindow.applied(to: global)

		#expect(AppearanceOverride.privateWindow.theme == .dark)
		#expect(resolved.tint.intensity == 0)
		#expect(resolved.gradient == nil)
		#expect(!resolved.matchesSite)
	}

	@Test
	internal func itsChromeIsNearBlackAndKeepsItsStep() {
		let window = ChromePalette(tint: .init(hue: 0, intensity: 0), surface: .sidebar, isDark: true)
		let dimmed = window.dimmed(by: ChromePalette.privateDimming)

		#expect(dimmed.top.luma < 0.07)
		#expect(dimmed.bottom.luma < 0.07)
		#expect(dimmed.top.luma < window.top.luma)
		#expect((dimmed.bottom.luma - dimmed.top.luma) * (window.bottom.luma - window.top.luma) >= 0)
	}

	@Test
	internal func itsSpaceShowsTheEyeglasses() {
		#expect(SpaceIcon.incognito.rawValue == "eyeglasses")
	}
}
