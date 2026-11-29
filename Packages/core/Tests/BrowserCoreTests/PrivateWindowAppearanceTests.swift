import BrowserCore
import Foundation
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

	/// DEV-1408: the new defaults (a lighter light material, a fainter tint, no texture, Match
	/// site on) don't reach a private window. It's dark, so it reads the dark material; its
	/// color is the dimmed neutral whatever the default tint is; and that color never drops
	/// under 70% over see-through chrome.
	@Test
	internal func theNewDefaultsDoNotLightenAPrivateWindow() {
		let before = ChromeAppearance(tint: .shipped, grain: .init(isEnabled: true, intensity: 0.18, size: 1))
		let now = BrowserPreferences().chromeAppearance
		let look = AppearanceOverride.privateWindow.applied(to: now)
		#expect(look.tint.intensity == 0)
		#expect(look.gradient == nil)
		#expect(!look.matchesSite)
		#expect(AppearanceOverride.privateWindow.theme == .dark)

		// The same chrome color as before the defaults changed, on both surfaces.
		for surface in ChromePalette.Surface.allCases {
			let old = ChromePalette(
				tint: AppearanceOverride.privateWindow.applied(to: before).tint,
				surface: surface,
				isDark: true
			)
			#expect(ChromePalette(tint: look.tint, surface: surface, isDark: true) == old)
		}
		#expect(ChromePalette.privateDimming == 0.31)

		// At its intensity of 0 an ordinary window is clear; a private one stays 70% its color.
		func opacity(minimum: Double) -> Double {
			TranslucentChrome.opacity(
				intensity: look.tint.intensity,
				isEnabled: true,
				reduceTransparency: false,
				increaseContrast: false,
				minimum: minimum
			)
		}
		#expect(opacity(minimum: TranslucentChrome.privateMinimumOpacity) == 0.7)
		#expect(opacity(minimum: TranslucentChrome.minimumOpacity) == 0)

		// Dark's material is its own: a 5% veil and an 8% empty page, whatever light has.
		var materials = WindowMaterials.default
		#expect(materials.light.veil == 0.2)
		materials.light = .init(veil: 1, emptyPage: 1)
		#expect(materials[isDark: true] == WindowMaterial(veil: 0.05))
		#expect(materials[isDark: true].emptyPageStrength(isDark: true) == 0.08)
	}

	/// No texture on a new install (DEV-1408); a private window adds none of its own.
	@Test
	internal func aNewInstallHasNoTextureAndAChosenOneIsKept() throws {
		#expect(!BrowserPreferences().chromeAppearance.grain.isEnabled)
		#expect(!ChromeGrain.default.isEnabled)
		#expect(ChromeGrain.default.intensity == 0.18)
		#expect(!AppearanceOverride.privateWindow.applied(to: BrowserPreferences().chromeAppearance).grain.isEnabled)

		// Preferences saved with a texture keep it, and a theme that never chose one follows them.
		let saved = try JSONEncoder().encode(BrowserPreferences(grainEnabled: true))
		let loaded = try JSONDecoder().decode(BrowserPreferences.self, from: saved)
		#expect(loaded.chromeAppearance.grain == ChromeGrain(isEnabled: true, intensity: 0.18, size: 1))
		#expect(AppearanceOverride(tintHue: 30).applied(to: loaded.chromeAppearance).grain.isEnabled)
		#expect(!AppearanceOverride(tintHue: 30).applied(to: BrowserPreferences().chromeAppearance).grain.isEnabled)

		// Choosing a texture over the default turns on the faint grain Arx shipped with.
		let chosen = AppearanceOverride().settingThemeTexture(.noise).applied(to: BrowserPreferences().chromeAppearance)
		#expect(chosen.grain == ChromeGrain(isEnabled: true, intensity: 0.18, size: 1, texture: .noise))
	}

	@Test
	internal func itsSpaceShowsTheEyeglasses() {
		#expect(SpaceIcon.incognito.rawValue == "eyeglasses")
	}
}
