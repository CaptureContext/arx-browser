import BrowserCore
import Foundation
import Testing

/// The window materials (25 Nov 2026): one for light and one for dark, kept with the preferences
/// and read back whatever a later or earlier Arx saved.
internal struct WindowMaterialTests {
	@Test
	internal func lightAndDarkAreTheirOwn() {
		var materials = WindowMaterials()
		materials[isDark: true].material = .sidebar
		#expect(materials.dark.material == .sidebar)
		#expect(materials.light == .default(isDark: false))
		#expect(materials[isDark: false] == .default(isDark: false))
	}

	/// DEV-1408: the HUD material, always active, not emphasized; no veil in light and 5% in
	/// dark; an empty page 30% solid in light and an 8% shade in dark; a site's color at 10%.
	@Test(arguments: [false, true])
	internal func eachAppearanceHasItsOwnDefault(_ isDark: Bool) {
		let material = WindowMaterial.default(isDark: isDark)
		#expect(material.material == .hudWindow)
		#expect(material.state == .active)
		#expect(!material.isEmphasized)
		#expect(material.veil == (isDark ? 0.05 : 0))
		#expect(material.emptyPage == nil)
		#expect(material.emptyPageStrength(isDark: isDark) == (isDark ? 0.08 : 0.3))
		#expect(WindowMaterials.default[isDark: isDark] == material)
		#expect(WindowMaterials.default.siteColorOpacity == 0.1)
		#expect(BrowserPreferences().windowMaterials == .default)
	}

	/// Reset to Default shows only for a material that draws differently from the default.
	@Test(arguments: [false, true])
	internal func anEmptyPageAtTheDefaultsStrengthIsStillTheDefault(_ isDark: Bool) {
		var material = WindowMaterial.default(isDark: isDark)
		#expect(material.isDefault(isDark: isDark))
		#expect(!material.isDefault(isDark: !isDark))

		material.emptyPage = WindowMaterial.defaultEmptyPage(isDark: isDark)
		#expect(material.isDefault(isDark: isDark))

		material.emptyPage = 0.5
		#expect(!material.isDefault(isDark: isDark))
	}

	@Test
	internal func aMaterialALaterArxAddedReadsAsTheDefaultAndNumbersAreClamped() throws {
		let json = #"{"dark": {"material": "liquidGlass", "state": "inactive", "veil": 4}, "siteColorOpacity": 7}"#
		let materials = try JSONDecoder().decode(WindowMaterials.self, from: Data(json.utf8))
		#expect(materials.dark.material == .hudWindow)
		#expect(materials.dark.state == .inactive)
		#expect(materials.dark.veil == 1)
		#expect(materials.light == .default(isDark: false))
		#expect(materials.siteColorOpacity == 1)
	}

	/// DEV-1408: what a build with the old defaults saved (a 45% veil for both, no empty page)
	/// is kept as chosen; the empty page it never saved follows the new default.
	@Test
	internal func materialsSavedWithTheOldDefaultsKeepTheirVeil() throws {
		let saved = #"{"material": "hudWindow", "state": "active", "isEmphasized": false, "veil": 0.45}"#
		let json = #"{"light": \#(saved), "dark": \#(saved), "siteColorOpacity": 0.1}"#
		let materials = try JSONDecoder().decode(WindowMaterials.self, from: Data(json.utf8))
		for isDark in [false, true] {
			let material = materials[isDark: isDark]
			#expect(material == WindowMaterial(veil: 0.45))
			#expect(!material.isDefault(isDark: isDark))
			#expect(material.emptyPageStrength(isDark: isDark) == WindowMaterial.defaultEmptyPage(isDark: isDark))
		}

		// A chosen empty page is kept too, and reads back as saved.
		let chosen = WindowMaterials(
			light: .init(material: .sidebar, veil: 0.2, emptyPage: 0.55),
			dark: .init(state: .followsWindow, isEmphasized: true, veil: 0.45, emptyPage: 0.16),
			siteColorOpacity: 0.4
		)
		let data = try JSONEncoder().encode(chosen)
		#expect(try JSONDecoder().decode(WindowMaterials.self, from: data) == chosen)
	}

	/// A field that was never saved takes its own appearance's default, not the other's.
	@Test
	internal func aFieldNeverSavedTakesItsAppearancesDefault() throws {
		let json = #"{"light": {"material": "menu"}, "dark": {"material": "menu"}}"#
		let materials = try JSONDecoder().decode(WindowMaterials.self, from: Data(json.utf8))
		#expect(materials.light == WindowMaterial(material: .menu, veil: 0))
		#expect(materials.dark == WindowMaterial(material: .menu, veil: 0.05))

		let dark = #"{"veil": null, "light": 3}"#
		let unreadable = try JSONDecoder().decode(WindowMaterials.self, from: Data(dark.utf8))
		#expect(unreadable == .default)
	}

	@Test
	internal func preferencesSavedBeforeWindowMaterialsUseTheDefault() throws {
		var preferences = BrowserPreferences()
		preferences.windowMaterials.dark.veil = 0.5
		let data = try JSONEncoder().encode(preferences)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: data).windowMaterials.dark.veil == 0.5)

		var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		object["windowMaterials"] = nil
		let older = try JSONSerialization.data(withJSONObject: object)
		#expect(try JSONDecoder().decode(BrowserPreferences.self, from: older).windowMaterials == .default)
	}
}
