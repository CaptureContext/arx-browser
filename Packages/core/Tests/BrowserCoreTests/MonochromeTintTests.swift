import BrowserCore
import CustomDump
import Foundation
import Testing

/// Greys in the theme editor (DEV-1409): a tint marked monochrome has no color at any
/// intensity, and everything saved before greys reads back and is written as it was.
internal struct MonochromeTintTests {
	private static let surfaces: [(ChromePalette.Surface, Bool)] = ChromePalette.Surface.allCases.flatMap { surface in
		[(surface, false), (surface, true)]
	}

	// MARK: - The palette

	@Test(arguments: [0, 0.2, 0.6, 1])
	internal func aGreyHasNoColorAtAnyIntensity(_ intensity: Double) {
		for (surface, isDark) in Self.surfaces {
			let palette = ChromePalette(
				tint: .init(hue: 20, intensity: intensity, isMonochrome: true),
				surface: surface,
				isDark: isDark
			)
			for stop in [palette.top, palette.bottom] {
				#expect(stop.red == stop.green && stop.green == stop.blue)
			}
		}
	}

	/// Whatever the hue, and the same neutral a color fades to at no intensity.
	@Test
	internal func aGreyAtNoIntensityIsTheNeutralEveryColorFadesTo() {
		for (surface, isDark) in Self.surfaces {
			let grey = ChromePalette(tint: .init(hue: 20, intensity: 0, isMonochrome: true), surface: surface, isDark: isDark)
			let color = ChromePalette(tint: .init(hue: 300, intensity: 0), surface: surface, isDark: isDark)
			#expect(abs(grey.top.luma - color.top.luma) < 0.000_001)
			#expect(abs(grey.top.red - color.top.red) < 0.000_001)
			#expect(grey == ChromePalette(tint: .init(hue: 200, intensity: 0, isMonochrome: true), surface: surface, isDark: isDark))
		}
	}

	/// Darker with intensity in light appearance and lighter in dark, inside the band where
	/// Arx's text keeps its contrast.
	@Test
	internal func intensityDeepensAGreyInsideTheLegibleBand() {
		for (surface, isDark) in Self.surfaces {
			let lumas = [0, 0.2, 0.6, 1].map { intensity in
				ChromePalette(
					tint: .init(intensity: intensity, isMonochrome: true),
					surface: surface,
					isDark: isDark
				).top.luma
			}
			#expect(lumas == lumas.sorted(by: isDark ? (<) : (>)))
			#expect(Set(lumas).count == lumas.count)

			let band = ChromePalette.SiteAdjustment.lightness(surface, isDark: isDark)
			for luma in lumas {
				#expect(band.contains(luma), "\(surface), dark \(isDark): \(luma) outside \(band)")
			}
		}
	}

	@Test
	internal func automaticAccentOverAGreyIsGraphite() {
		for isDark in [false, true] {
			expectNoDifference(
				ChromeAccent.automatic(tint: .init(hue: 20, intensity: 0.6, isMonochrome: true), isDark: isDark),
				ChromeAccent.Preset.graphite.accent.rgb
			)
			#expect(ChromeAccent.automatic(tint: .default, isDark: isDark) == ChromeAccent.shipped(isDark: isDark))
		}
	}

	// MARK: - Saved themes

	@Test
	internal func aTintSavedBeforeGreysReadsAndWritesAsItWas() throws {
		let saved = #"{"hue":30,"intensity":0.4}"#
		let tint = try JSONDecoder().decode(ChromeTint.self, from: Data(saved.utf8))
		expectNoDifference(tint, .init(hue: 30, intensity: 0.4))
		#expect(!tint.isMonochrome)

		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		expectNoDifference(String(decoding: try encoder.encode(tint), as: UTF8.self), saved)

		let grey = ChromeTint(hue: 30, intensity: 0.4, isMonochrome: true)
		let written = try encoder.encode(grey)
		expectNoDifference(String(decoding: written, as: UTF8.self), #"{"hue":30,"intensity":0.4,"isMonochrome":true}"#)
		expectNoDifference(try JSONDecoder().decode(ChromeTint.self, from: written), grey)
		expectNoDifference(grey.normalized, grey)
	}

	@Test
	internal func anOverrideSavedBeforeGreysReadsAndWritesAsItWas() throws {
		let saved = #"{"gradient":{"angle":135,"stops":[{"hue":70,"intensity":0.5}]},"theme":"dark","tintHue":30,"tintIntensity":0.5}"#
		let override = try JSONDecoder().decode(AppearanceOverride.self, from: Data(saved.utf8))
		expectNoDifference(
			override,
			.init(theme: .dark, tintHue: 30, tintIntensity: 0.5, gradient: .init(stops: [.init(hue: 70, intensity: 0.5)]))
		)
		#expect(override.tintMonochrome == nil)

		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		expectNoDifference(String(decoding: try encoder.encode(override), as: UTF8.self), saved)

		// Edited to another color, it still carries no mark.
		let edited = override.settingThemeColors([.init(hue: 200, intensity: 0.3)], over: .default)
		let written = String(decoding: try encoder.encode(edited), as: UTF8.self)
		#expect(!written.contains("onochrome"))
	}

	@Test
	internal func aGreyReadsBackAsSavedInAThemeAndInThePreferences() throws {
		let grey = AppearanceOverride().settingThemeDots(
			.init(angle: 240, distance: 0.4, isMonochrome: true),
			over: .default
		)
		expectNoDifference(grey.tintMonochrome, true)
		expectNoDifference(grey.tintIntensity, 0.6)
		let data = try JSONEncoder().encode(grey)
		expectNoDifference(try JSONDecoder().decode(AppearanceOverride.self, from: data), grey)
		expectNoDifference(grey.themeDots(over: .default), .init(angle: 240, distance: 0.4, isMonochrome: true))
		#expect(grey.applied(to: .default).tint.isMonochrome)

		var preferences = BrowserPreferences()
		preferences.chromeAppearance = grey.applied(to: preferences.chromeAppearance)
		try preferences.validate()
		let loaded = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(preferences))
		expectNoDifference(loaded.chromeTint, .init(hue: 240, intensity: 0.6, isMonochrome: true))
		expectNoDifference(AppearanceOverride(loaded.chromeAppearance).tintMonochrome, true)
	}

	// MARK: - Levels

	@Test
	internal func aGreyGoesWithTheHueAcrossLevels() {
		let greyProfile = AppearanceOverride(tintHue: 240, tintIntensity: 0.6, tintMonochrome: true)
		let greyGlobal = greyProfile.applied(to: .default)

		// A space that picks a hue picks a color, whatever is above it.
		let colored = AppearanceOverride(tintHue: 30)
		#expect(!colored.over(greyProfile).applied(to: .default).tint.isMonochrome)
		#expect(!colored.applied(to: greyGlobal).tint.isMonochrome)

		// One that changes only the intensity, or nothing, keeps the grey above it.
		let fainter = AppearanceOverride(tintIntensity: 0.2)
		expectNoDifference(
			fainter.over(greyProfile).applied(to: .default).tint,
			.init(hue: 240, intensity: 0.2, isMonochrome: true)
		)
		#expect(fainter.applied(to: greyGlobal).tint.isMonochrome)
		#expect(AppearanceOverride().applied(to: greyGlobal).tint.isMonochrome)
		#expect(ChromeAppearance.resolve(global: .default, profile: greyProfile, space: .init(theme: .dark)).tint.isMonochrome)

		// Back to the level above drops it with the rest of the tint.
		expectNoDifference(greyProfile.inheritingTint(), .init())
		#expect(greyProfile.overridesTint)
		#expect(AppearanceOverride(tintMonochrome: true).overridesTint)
	}

	// MARK: - Editing

	@Test
	internal func theIntensitySliderKeepsAGreyAndTheFieldPicksAColor() {
		let grey = AppearanceOverride().settingThemeDots(
			.init(angle: 240, distance: 0.4, isMonochrome: true),
			over: .default
		)
		let deeper = grey.settingThemeIntensity(1, over: .default)
		expectNoDifference(deeper.themeColors(over: .default), [.init(hue: 240, intensity: 1, isMonochrome: true)])

		// Over a grey inherited from above, too.
		let inherited = grey.applied(to: .default)
		expectNoDifference(
			AppearanceOverride().settingThemeIntensity(0.2, over: inherited).themeColors(over: inherited),
			[.init(hue: 240, intensity: 0.2, isMonochrome: true)]
		)

		let dots = ThemeDots(angle: 240, distance: 0.4, isMonochrome: true)
		#expect(dots.colors.map(\.isMonochrome) == [true])
		#expect(dots.adding() == nil)
		#expect(dots.removing() == nil)

		let moved = dots.moving(to: .init(x: 0.5, y: 0))
		#expect(!moved.isMonochrome)
		expectNoDifference(
			grey.settingThemeDots(moved, over: .default),
			AppearanceOverride().settingThemeColors([.init(hue: 0, intensity: 0.5)], over: .default)
		)
	}

	@Test
	internal func anAgentChoosingAHueLeavesAGrey() throws {
		let grey = AppearanceOverride(tintHue: 240, tintIntensity: 0.6, tintMonochrome: true)
		expectNoDifference(
			AutomationAppearanceChange(set: .init(tintHue: 30)).applied(to: grey),
			.init(tintHue: 30, tintIntensity: 0.6)
		)
		expectNoDifference(
			AutomationAppearanceChange(set: .init(tintIntensity: 0.3)).applied(to: grey),
			.init(tintHue: 240, tintIntensity: 0.3, tintMonochrome: true)
		)
		expectNoDifference(
			AutomationAppearanceChange(inherit: [.tintHue]).applied(to: grey),
			.init(tintIntensity: 0.6)
		)

		var preferences = BrowserPreferences(chromeTint: .init(hue: 240, intensity: 0.6, isMonochrome: true))
		preferences = try preferences.applying([.init(key: .tintIntensity, value: .number(0.4))])
		#expect(preferences.chromeTint.isMonochrome)
		preferences = try preferences.applying([.init(key: .tintHue, value: .number(30))])
		expectNoDifference(preferences.chromeTint, .init(hue: 30, intensity: 0.4))
	}
}
