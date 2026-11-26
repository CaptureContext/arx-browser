import BrowserCore
import BrowserWorkspaceClient
import Foundation
import SettingsFeature
import Testing
import _ComposableArchitecture

extension IntegrationFeatureTests {
	/// Settings › Appearance › Window material (25 Nov 2026): light and dark each keep their own,
	/// values are clamped, and Reset to Default puts back only the one edited.
	@Test
	internal func windowMaterialIsSetPerAppearanceAndReset() async {
		let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
		let dark = WindowMaterial(material: .hudWindow, state: .active, isEmphasized: true, veil: 0.7, colorFloor: 0.2)

		await store.send(.appearance(.ui(.windowMaterial(dark, isDark: true)))) {
			$0.$windowMaterials.withLock { $0.dark = dark }
		}

		// Out of range is clamped; light is its own.
		let light = WindowMaterial(material: .sidebar, veil: 3, colorFloor: -1)
		await store.send(.appearance(.ui(.windowMaterial(light, isDark: false)))) {
			$0.$windowMaterials.withLock { $0.light = WindowMaterial(material: .sidebar, veil: 1, colorFloor: 0) }
		}

		// The same again changes nothing.
		await store.send(.appearance(.ui(.windowMaterial(dark, isDark: true))))

		await store.send(.appearance(.ui(.resetWindowMaterial(isDark: true)))) {
			$0.$windowMaterials.withLock { $0.dark = .default }
		}
	}
}
