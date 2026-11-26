import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// The app-wide window background. Profiles and spaces build on it.
internal struct AppearanceSettingsSection: View {
	internal let store: StoreOf<SettingsAppearance>

	internal init(store: StoreOf<SettingsAppearance>) {
		self.store = store
	}

	internal var body: some View {
		SettingsSection(
			String.localized(.appUI.appearance.windowBackground),
			caption: String.localized(.appUI.appearance.backgroundDescription)
		) {
			// The theme panel a space's popover shows (DEV-1286), inline in the page.
			SpaceThemeEditor(
				level: .global,
				layout: .settings,
				choices: .init(store.chromeAppearance),
				inherited: .default,
				offersMatchSite: store.matchSiteAvailable,
				offersAccent: ChromeAccent.isEnabled(),
				onCommit: { store.send(.ui(.chromeAppearance($0.applied(to: .default)))) },
				onClear: { store.send(.ui(.resetAppearance)) },
				matchSiteRow: { AnyView($0.settingsAnchor(.matchSite)) }
			)

			// Over see-through windows a matched site's color lies over the window material at
			// its own strength (25 Nov 2026).
			if store.matchSiteAvailable, store.chromeAppearance.matchesSite, TranslucentChrome.isEnabledForThisLaunch {
				SettingsRow(String.localized(.appUI.appearance.matchSiteIntensity)) {
					HStack(spacing: 8) {
						Slider(
							value: Binding(
								get: { store.windowMaterials.siteColorOpacity },
								set: { store.send(.ui(.siteColorOpacity($0))) }
							),
							in: 0 ... 1
						)
						.controlSize(.small)
						.frame(width: 160)
						Text(store.windowMaterials.siteColorOpacity, format: .percent.precision(.fractionLength(0)))
							.monospacedDigit()
							.foregroundStyle(.secondary)
							.frame(width: 40, alignment: .trailing)
					}
				}
			}
		}
	}
}
