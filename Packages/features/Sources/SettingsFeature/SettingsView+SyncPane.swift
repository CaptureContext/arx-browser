import AppUI
import SwiftUI

extension SettingsView {
	/// Settings › Sync (DEV-1336): iCloud Sync, which was a section of the Arx pane, with its rows as
	/// they were.
	internal static var syncSearchIndex: [SettingsSearchEntry] {
		[
			.init(
				String.localized(.appUI.settings.iCloudSync.title),
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.iCloudSync)),
				in: .sync,
				destination: .row(.sync, .iCloudSync)
			),
			.init(
				SettingsPage.iCloudData.title,
				keywords: SettingsSearchEntry.keywords(String.localized(.appUI.settingsSearch.keywords.iCloudData)),
				in: .sync,
				destination: .page(.iCloudData)
			),
		]
	}

	internal var syncPane: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			ICloudSyncSettingsSection(store: store.scope(state: \.iCloudSync, action: \.iCloudSync))

			// What Arx keeps in iCloud, to delete by hand (DEV-1484).
			if store.iCloudSync.isAvailable, store.iCloudSync.status.isEnabled {
				SettingsSection {
					pageRow(.iCloudData)
				}
			}
		}
		.settingsAnchor(.iCloudSync)
	}
}
