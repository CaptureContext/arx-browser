import AppUpdaterClient
import SettingsFeature
import SwiftUI
import _ComposableArchitecture

/// What's New after an update (DEV-888). SettingsFeature holds it while the updater reports it;
/// the main window shows it as a sheet, and its link opens the full release notes in a new tab.
/// Settings' other links to the web, the Acknowledgments page's, open in a new tab here too.
@Reducer
internal struct WhatsNewPresentation {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	internal init() {}

	internal var body: some ReducerOf<Self> {
		Pullback(\.settings.updates.delegate.openReleaseNotes) { _, url in
			.send(.main(.ui(.openInNewTab(url))))
		}

		// Settings › Arx › Acknowledgments opens each entry's site the same way.
		Pullback(\.settings.arx.delegate.openAcknowledgment) { _, url in
			.send(.main(.ui(.openInNewTab(url))))
		}
	}
}
