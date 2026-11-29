import BrowserCore
import SwiftUI

extension AutomationPreset {
	/// The preset's name, as the preset menus list it (DEV-1421).
	public var title: String {
		switch self {
		case .readOnly: String.localized(.appUI.automation.preset.name.readOnly)
		case .askFirst: String.localized(.appUI.automation.preset.name.askFirst)
		case .standard: String.localized(.appUI.automation.preset.name.standard)
		case .extensive: String.localized(.appUI.automation.preset.name.extensive)
		case .full: String.localized(.appUI.automation.preset.name.full)
		}
	}

	/// One line under the row that chose it: what an agent may do, and when it asks.
	public var detail: String {
		switch self {
		case .readOnly: String.localized(.appUI.automation.preset.detail.readOnly)
		case .askFirst: String.localized(.appUI.automation.preset.detail.askFirst)
		case .standard: String.localized(.appUI.automation.preset.detail.standard)
		case .extensive: String.localized(.appUI.automation.preset.detail.extensive)
		case .full: String.localized(.appUI.automation.preset.detail.full)
		}
	}
}

/// The preset for all profiles: one of the five, from the most careful to the least.
public struct AutomationPresetPicker: View {
	private let title: String
	private let selection: Binding<AutomationPreset>

	public init(
		_ title: String,
		selection: Binding<AutomationPreset>
	) {
		self.title = title
		self.selection = selection
	}

	public var body: some View {
		Picker(title, selection: selection) {
			ForEach(AutomationPreset.allCases, id: \.self) { preset in
				Text(preset.title).tag(preset)
			}
		}
	}
}

/// A profile's own preset: the one for all profiles, named in the first item, or one of the five.
public struct AutomationProfilePresetPicker: View {
	private let title: String
	private let selection: Binding<AutomationPreset?>
	private let inherited: AutomationPreset

	public init(
		_ title: String,
		selection: Binding<AutomationPreset?>,
		inherited: AutomationPreset
	) {
		self.title = title
		self.selection = selection
		self.inherited = inherited
	}

	public var body: some View {
		Picker(title, selection: selection) {
			Text(localized: .appUI.automation.preset.sameAsAllProfiles(inherited.title))
				.tag(AutomationPreset?.none)
			Divider()
			ForEach(AutomationPreset.allCases, id: \.self) { preset in
				Text(preset.title).tag(Optional(preset))
			}
		}
	}
}
