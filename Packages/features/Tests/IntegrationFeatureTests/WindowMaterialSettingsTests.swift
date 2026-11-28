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
		let dark = WindowMaterial(material: .sidebar, state: .followsWindow, isEmphasized: true, veil: 0.7, emptyPage: 0.3)

		await store.send(.appearance(.ui(.windowMaterial(dark, isDark: true)))) {
			$0.$windowMaterials.withLock { $0.dark = dark }
		}

		// Out of range is clamped; light is its own.
		let light = WindowMaterial(material: .menu, veil: 3, emptyPage: -1)
		await store.send(.appearance(.ui(.windowMaterial(light, isDark: false)))) {
			$0.$windowMaterials.withLock { $0.light = WindowMaterial(material: .menu, veil: 1, emptyPage: 0) }
		}

		// The same again changes nothing.
		await store.send(.appearance(.ui(.windowMaterial(dark, isDark: true))))

		await store.send(.appearance(.ui(.resetWindowMaterial(isDark: true)))) {
			$0.$windowMaterials.withLock { $0.dark = .default(isDark: true) }
		}
		#expect(store.state.windowMaterials.dark.veil == 0.05)

		// Light goes back to its own default, which has no veil (DEV-1408).
		await store.send(.appearance(.ui(.resetWindowMaterial(isDark: false)))) {
			$0.$windowMaterials.withLock { $0.light = .default(isDark: false) }
		}
		#expect(store.state.windowMaterials == .default)

		// A matched site's color has its own strength, 0.1 at first.
		await store.send(.appearance(.ui(.siteColorOpacity(0.25)))) {
			$0.$windowMaterials.withLock { $0.siteColorOpacity = 0.25 }
		}
		await store.send(.appearance(.ui(.siteColorOpacity(.nan))))
	}

	/// An empty pane's strength defaults per appearance (DEV-1408): the page's color 30% solid
	/// in light, an 8% shade in dark.
	@Test
	internal func emptyPageStrengthDefaultsPerAppearance() {
		#expect(WindowMaterial.default(isDark: false).emptyPageStrength(isDark: false) == 0.3)
		#expect(WindowMaterial.default(isDark: true).emptyPageStrength(isDark: true) == 0.08)
		#expect(WindowMaterial(emptyPage: 0.3).emptyPageStrength(isDark: true) == 0.3)
	}
}
