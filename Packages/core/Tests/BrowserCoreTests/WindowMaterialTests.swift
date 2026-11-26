import BrowserCore
import Foundation
import Testing

/// The window materials (25 Nov 2026): one for light and one for dark, kept with the preferences
/// and read back whatever a later or earlier Arx saved.
internal struct WindowMaterialTests {
	@Test
	internal func lightAndDarkAreTheirOwn() {
		var materials = WindowMaterials()
		materials[isDark: true].material = .hudWindow
		#expect(materials.dark.material == .hudWindow)
		#expect(materials.light == .default)
		#expect(materials[isDark: false] == .default)
	}

	@Test
	internal func theDefaultIsTheHUDMaterialAlwaysActiveUnderAVeil() {
		#expect(WindowMaterial.default.material == .hudWindow)
		#expect(WindowMaterial.default.state == .active)
		#expect(!WindowMaterial.default.isEmphasized)
		#expect(WindowMaterial.default.veil == 0.45)
		#expect(WindowMaterials.default.siteColorOpacity == 0.1)
	}

	@Test
	internal func aMaterialALaterArxAddedReadsAsTheDefaultAndNumbersAreClamped() throws {
		let json = #"{"dark": {"material": "liquidGlass", "state": "inactive", "veil": 4}, "siteColorOpacity": 7}"#
		let materials = try JSONDecoder().decode(WindowMaterials.self, from: Data(json.utf8))
		#expect(materials.dark.material == WindowMaterial.default.material)
		#expect(materials.dark.state == .inactive)
		#expect(materials.dark.veil == 1)
		#expect(materials.light == .default)
		#expect(materials.siteColorOpacity == 1)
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
