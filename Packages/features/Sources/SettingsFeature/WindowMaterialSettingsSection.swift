import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Settings › Appearance & Sound › Window material (25 Nov 2026): what see-through windows draw
/// behind their color, for light and for dark. It edits the appearance this window shows first,
/// and the other with Edit for.
internal struct WindowMaterialSettingsSection: View {
	internal let store: StoreOf<SettingsAppearance>

	@Environment(\.colorScheme)
	private var colorScheme

	/// The appearance being edited; nil follows the one Settings shows.
	@State
	private var editsDark: Bool?

	internal init(store: StoreOf<SettingsAppearance>) {
		self.store = store
	}

	private var isDark: Bool { editsDark ?? (colorScheme == .dark) }

	private var material: WindowMaterial { store.windowMaterials[isDark: isDark] }

	internal var body: some View {
		SettingsSection(
			String.localized(.appUI.appearance.windowMaterial),
			caption: String.localized(.appUI.appearance.windowMaterialDescription)
		) {
			SettingsRow(String.localized(.appUI.appearance.windowMaterialEditing)) {
				Picker(
					String.localized(.appUI.appearance.windowMaterialEditing),
					selection: Binding(get: { isDark }, set: { editsDark = $0 })
				) {
					Text(localized: .appUI.appearance.themeLight).tag(false)
					Text(localized: .appUI.appearance.themeDark).tag(true)
				}
				.pickerStyle(.segmented)
				.labelsHidden()
				.fixedSize()
			}
			SettingsRow(String.localized(.appUI.appearance.windowMaterialKind)) {
				Picker(
					String.localized(.appUI.appearance.windowMaterialKind),
					selection: binding(\.material)
				) {
					ForEach(WindowMaterial.Material.allCases, id: \.self) { kind in
						Text(kind.title).tag(kind)
					}
				}
				.labelsHidden()
				.fixedSize()
			}
			SettingsRow(String.localized(.appUI.appearance.windowMaterialState)) {
				Picker(
					String.localized(.appUI.appearance.windowMaterialState),
					selection: binding(\.state)
				) {
					ForEach(WindowMaterial.State.allCases, id: \.self) { state in
						Text(state.title).tag(state)
					}
				}
				.labelsHidden()
				.fixedSize()
			}
			SettingsToggle(
				String.localized(.appUI.appearance.windowMaterialEmphasized),
				isOn: binding(\.isEmphasized)
			)
			slider(String.localized(.appUI.appearance.windowMaterialVeil), value: binding(\.veil))
			slider(
				String.localized(.appUI.appearance.windowMaterialEmptyPage),
				value: Binding(
					get: { material.emptyPageStrength(isDark: isDark) },
					set: { value in
						var changed = material
						changed.emptyPage = value
						store.send(.ui(.windowMaterial(changed, isDark: isDark)))
					}
				)
			)
			if !material.isDefault(isDark: isDark) {
				SettingsRow("") {
					Button(String.localized(.appUI.appearance.reset)) {
						store.send(.ui(.resetWindowMaterial(isDark: isDark)))
					}
					.buttonStyle(.link)
				}
			}
		}
	}

	private func binding<Value>(_ keyPath: WritableKeyPath<WindowMaterial, Value>) -> Binding<Value> {
		Binding(
			get: { material[keyPath: keyPath] },
			set: { value in
				var changed = material
				changed[keyPath: keyPath] = value
				store.send(.ui(.windowMaterial(changed, isDark: isDark)))
			}
		)
	}

	private func slider(
		_ title: String,
		value: Binding<Double>
	) -> some View {
		SettingsRow(title) {
			HStack(spacing: 8) {
				Slider(value: value, in: 0 ... 1)
					.controlSize(.small)
					.frame(width: 160)
				Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
					.monospacedDigit()
					.foregroundStyle(.secondary)
					.frame(width: 40, alignment: .trailing)
			}
		}
	}
}

extension WindowMaterial.Material {
	internal var title: String {
		switch self {
		case .underWindowBackground: String.localized(.appUI.appearance.material.underWindowBackground)
		case .windowBackground: String.localized(.appUI.appearance.material.windowBackground)
		case .sidebar: String.localized(.appUI.appearance.material.sidebar)
		case .headerView: String.localized(.appUI.appearance.material.headerView)
		case .contentBackground: String.localized(.appUI.appearance.material.contentBackground)
		case .underPageBackground: String.localized(.appUI.appearance.material.underPageBackground)
		case .titlebar: String.localized(.appUI.appearance.material.titlebar)
		case .menu: String.localized(.appUI.appearance.material.menu)
		case .popover: String.localized(.appUI.appearance.material.popover)
		case .sheet: String.localized(.appUI.appearance.material.sheet)
		case .hudWindow: String.localized(.appUI.appearance.material.hudWindow)
		case .fullScreenUI: String.localized(.appUI.appearance.material.fullScreenUI)
		case .toolTip: String.localized(.appUI.appearance.material.toolTip)
		}
	}
}

extension WindowMaterial.State {
	internal var title: String {
		switch self {
		case .followsWindow: String.localized(.appUI.appearance.windowMaterialStateFollows)
		case .active: String.localized(.appUI.appearance.windowMaterialStateActive)
		case .inactive: String.localized(.appUI.appearance.windowMaterialStateInactive)
		}
	}
}
