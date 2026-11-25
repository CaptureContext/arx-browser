import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// The installed extensions a command bar lists as "Open ‹extension›" (DEV-1371): those whose
/// popup opens with no tab, in the profile the bar is for. Choosing one opens its popup, so
/// 1Password's vault can be viewed and its passwords copied with no page open.
///
/// The engine knows which extensions qualify, and this module doesn't know the engine, so the app
/// sets the live value: AppFeature's `CommandBarExtensionRows.engine`. Rows are read when the bar
/// opens, so an extension installed, turned off or removed since shows as it is now.
public struct CommandBarExtensionRows: Sendable {
	public var entries: @MainActor @Sendable (Profile.ID) -> [CommandBarFeature.Entry]

	public init(entries: @escaping @MainActor @Sendable (Profile.ID) -> [CommandBarFeature.Entry]) {
		self.entries = entries
	}

	/// No extension rows, as with an engine that can't open a popup with no tab, or in a test
	/// that doesn't ask for them.
	public static let none: Self = .init { _ in [] }
}

extension CommandBarExtensionRows: DependencyKey {
	public static var liveValue: Self { .none }
	public static var testValue: Self { .none }
	public static var previewValue: Self { .none }
}

extension DependencyValues {
	public var commandBarExtensionRows: CommandBarExtensionRows {
		get { self[CommandBarExtensionRows.self] }
		set { self[CommandBarExtensionRows.self] = newValue }
	}
}

extension CommandBarFeature.Entry {
	/// The row that opens an extension's popup with no tab (DEV-1371): "Open ‹name›", found by its
	/// name and, through its subtitle, by "extension".
	public init(
		extensionPopup extensionID: String,
		named name: String,
		profileID: Profile.ID
	) {
		self.init(
			presentation: .init(
				id: "extension-popup-" + extensionID,
				title: String.localized(.appUI.command.openExtension(name)),
				subtitle: String.localized(.appUI.command.extensionSubtitle),
				actionTitle: String.localized(.appUI.command.open),
				symbol: "puzzlepiece.extension"
			),
			intent: .openExtensionPopup(extensionID: extensionID, profileID: profileID),
			keywords: [name]
		)
	}
}
