import AppUI
import AppUpdaterClient
import BrowserCore
import DefaultBrowserClient
import SwiftUI
import _ComposableArchitecture

/// DEV-884: Helium's uBlock Origin, which Arx turns on and off for every profile, on the General
/// group's store.
internal struct SettingsContentBlockingSection: View {
	internal let store: StoreOf<SettingsGeneral>

	internal var body: some View {
		SettingsSection(
			String.localized(.appUI.settings.section.contentBlocking),
			footer: String.localized(.appUI.settings.contentBlockingExplanation)
		) {
			SettingsToggle(
				String.localized(.appUI.settings.contentBlocking),
				isOn: Binding(
					get: { store.general.blocksContent },
					set: { store.send(.ui(.blocksContent($0))) }
				)
			)
			.settingsAnchor(.contentBlocking)
			SettingsToggle(
				String.localized(.appUI.settings.blockCookieBanners),
				detail: String.localized(.appUI.settings.blockCookieBannersExplanation),
				isOn: Binding(
					get: { store.general.blocksCookieBanners },
					set: { store.send(.ui(.blocksCookieBanners($0))) }
				)
			)
			.disabled(!store.general.blocksContent)
			SettingsRow(String.localized(.appUI.settings.contentBlockingDashboard)) {
				Button(String.localized(.appUI.settings.contentBlockingDashboardButton)) {
					store.send(.ui(.openContentBlockingDashboard))
				}
				.disabled(!store.general.blocksContent)
			}
		}
	}
}

/// Check Now, the last check, and Sparkle's automatic check and download settings, on the
/// Updates group's store. In a build that can't update, a single row says why.
internal struct SettingsUpdatesSection: View {
	internal let store: StoreOf<SettingsUpdates>

	internal var body: some View {
		// The row is titled Updates, so the section has no title of its own (DEV-1241).
		SettingsSection(footer: String.localized(.appUI.settings.updatesDescription)) {
			SettingsRow(String.localized(.appUI.settings.updates), detail: updatesStatusText) {
				if store.status?.isChecking == true {
					ProgressView()
						.controlSize(.small)
						.accessibilityLabel(Text(localized: .appUI.settings.updatesChecking))
				}
				if store.status?.isReadyToInstall == true {
					Button(String.localized(.appUI.settings.updatesInstallNow)) {
						store.send(.ui(.installUpdate))
					}
				} else if store.status?.hasWaitingUpdate == true {
					// A found update, as the sidebar's Update button offers it (DEV-1437).
					Button(String.localized(.appUI.settings.updatesInstall)) {
						store.send(.ui(.installWaitingUpdate))
					}
					.disabled(store.status?.canCheck != true)
				} else if store.status?.isAvailable == true {
					Button(String.localized(.appUI.settings.updatesCheckNow)) {
						store.send(.ui(.checkForUpdates))
					}
					.disabled(store.status?.canCheck != true)
				}
			}
			.settingsAnchor(.updates)
			if store.status?.isAvailable == true {
				SettingsToggle(
					String.localized(.appUI.settings.updatesAutomaticChecks),
					isOn: Binding(
						get: { store.status?.automaticallyChecks == true },
						set: { store.send(.ui(.automaticallyChecksForUpdates($0))) }
					)
				)
				SettingsToggle(
					String.localized(.appUI.settings.updatesAutomaticDownloads),
					detail: String.localized(.appUI.settings.updatesAutomaticDownloadsDetail),
					isOn: Binding(
						get: { store.status?.automaticallyDownloads == true },
						set: { store.send(.ui(.automaticallyDownloadsUpdates($0))) }
					)
				)
				.disabled(store.status?.automaticallyChecks != true)
				if store.status?.offersBeta == true {
					SettingsRow(
						String.localized(.appUI.settings.updatesChannel),
						detail: String.localized(.appUI.settings.updatesChannelDetail)
					) {
						Picker(
							String.localized(.appUI.settings.updatesChannel),
							selection: Binding(
								get: { store.status?.channel ?? .stable },
								set: { store.send(.ui(.updateChannel($0))) }
							)
						) {
							Text(localized: .appUI.settings.updatesChannelStable).tag(AppUpdaterClient.Channel.stable)
							Text(localized: .appUI.settings.updatesChannelBeta).tag(AppUpdaterClient.Channel.beta)
						}
						.labelsHidden()
						.fixedSize()
					}
				}
			}
		}
	}

	private var updatesStatusText: String {
		guard let updates = store.status
		else { return String.localized(.appUI.settings.updatesNotSetUp) }

		switch updates.availability {
		case .unavailable(.debugBuild):
			return String.localized(.appUI.settings.updatesDevelopmentBuild)

		case .unavailable:
			return String.localized(.appUI.settings.updatesNotSetUp)

		case .available:
			if updates.isReadyToInstall {
				return String.localized(.appUI.settings.updatesReadyToInstall)
			}
			if updates.foundUpdate != nil {
				return String.localized(.appUI.settings.updatesAvailable)
			}
			if updates.isChecking {
				return String.localized(.appUI.settings.updatesChecking)
			}
			guard let lastCheck = updates.lastCheck
			else { return String.localized(.appUI.settings.updatesNeverChecked) }

			return String.localized(
				.appUI.settings.updatesLastChecked(lastCheck.formatted(date: .abbreviated, time: .shortened))
			)
		}
	}
}
