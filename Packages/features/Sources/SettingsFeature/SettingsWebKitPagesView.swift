import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Settings › Advanced › WebKit (DEV-877): the switch and the row that opens the sites' own page
/// (DEV-1114).
internal struct SettingsWebKitPagesSection<SitesRow: View>: View {
	private let store: StoreOf<SettingsAdvanced>
	private let sitesRow: SitesRow

	internal init(
		store: StoreOf<SettingsAdvanced>,
		@ViewBuilder sitesRow: () -> SitesRow
	) {
		self.store = store
		self.sitesRow = sitesRow()
	}

	internal var body: some View {
		SettingsSection(
			String.localized(.appUI.settings.section.webKit),
			caption: String.localized(.appUI.settings.webKitPagesExplanation)
		) {
			SettingsToggle(
				String.localized(.appUI.settings.webKitPages),
				isOn: Binding(
					get: { store.webKitPages.isEnabled },
					set: { store.send(.ui(.webKitPagesEnabled($0))) }
				)
			)
			.settingsAnchor(.webKitPages)

			// DEV-1144: how protected media plays, FairPlay either way.
			SettingsRow(
				String.localized(.appUI.settings.protectedMedia),
				detail: String.localized(.appUI.settings.protectedMediaExplanation)
			) {
				Picker(
					String.localized(.appUI.settings.protectedMedia),
					selection: Binding(
						get: { store.webKitPages.protectedMedia },
						set: { store.send(.ui(.protectedMediaPlayback($0))) }
					)
				) {
					Text(localized: .appUI.settings.protectedMediaFairPlayInTab)
						.tag(ProtectedMediaPlayback.fairPlayInTab)
					Text(localized: .appUI.settings.protectedMediaWebKitPage)
						.tag(ProtectedMediaPlayback.webKitPage)
				}
				.labelsHidden()
				.fixedSize()
			}
			.settingsAnchor(.protectedMedia)

			SettingsToggle(
				String.localized(.appUI.settings.widevineAnswer),
				detail: String.localized(.appUI.settings.widevineAnswerExplanation),
				isOn: Binding(
					get: { store.webKitPages.answersWidevine },
					set: { store.send(.ui(.widevineAnswer($0))) }
				)
			)
			.settingsAnchor(.widevineAnswer)

			// DEV-1519: WebKit, Widevine or ask, while Widevine is behind its flag.
			if FeatureFlag.widevine.isOn() {
				SettingsRow(
					String.localized(.appUI.settings.protectedVideo),
					detail: String.localized(.appUI.settings.protectedVideoExplanation)
				) {
					Picker(
						String.localized(.appUI.settings.protectedVideo),
						selection: Binding(
							get: { store.protectedVideo.mode },
							set: { store.send(.ui(.protectedVideoMode($0))) }
						)
					) {
						Text(localized: .appUI.settings.protectedVideoWebKit)
							.tag(ProtectedVideoMode.webKit)
						Text(localized: .appUI.settings.protectedVideoWidevine)
							.tag(ProtectedVideoMode.widevine)
						Text(localized: .appUI.settings.protectedVideoAsk)
							.tag(ProtectedVideoMode.ask)
					}
					.labelsHidden()
					.fixedSize()
				}
				.settingsAnchor(.protectedVideo)
			}

			sitesRow
		}
	}
}

/// Settings › Advanced › WebKit sites (DEV-877, DEV-1114): the sites that open in WebKit pages,
/// Add Site… and Restore Defaults, greyed while WebKit pages are off. Add Site… and a click on a
/// site open the site form (DEV-1001).
internal struct SettingsWebKitSitesView: View {
	private let store: StoreOf<SettingsAdvanced>
	private let organization: BrowserOrganization?

	/// The search in the page's bar, which narrows the listed sites (DEV-1557).
	private let query: String

	@Environment(\.settingsToolbarAdd)
	private var addsFromToolbar

	internal init(
		store: StoreOf<SettingsAdvanced>,
		organization: BrowserOrganization? = nil,
		query: String = ""
	) {
		self.store = store
		self.organization = organization
		self.query = query
	}

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			sites
			if FeatureFlag.widevine.isOn(), let organization {
				SettingsProtectedVideoSitesView(store: store, organization: organization)
			}
		}
	}

	private var sites: some View {
		SettingsSection {
			let sites = SettingsSiteSearch.sites(store.webKitPages.sites, matching: query)
			ForEach(sites, id: \.self) { site in
				SettingsWebKitSiteRow(
					site: site,
					onEdit: { store.send(.ui(.siteDraft(.edit(.webKit, site: site, profileID: nil)))) },
					onRemove: { store.send(.ui(.removeWebKitSite(site))) }
				)
			}
			.disabled(!store.webKitPages.isEnabled)
			if sites.isEmpty, !SettingsSiteSearch.isEmpty(query) {
				SettingsSiteSearch.noMatches
			}

			HStack(spacing: 8) {
				if !addsFromToolbar {
					Button(String.localized(.appUI.settings.siteForm.addButton), systemImage: "plus") {
						store.send(.ui(.siteDraft(.new(.webKit, profileID: nil))))
					}
				}
				Spacer(minLength: 8)
				Button(String.localized(.appUI.settings.webKitRestoreDefaults)) {
					store.send(.ui(.restoreWebKitSites))
				}
				.disabled(store.webKitPages.hasDefaultSites)
			}
			.settingsRow()
			.disabled(!store.webKitPages.isEnabled)
		} footer: {
			if !store.webKitPages.isEnabled {
				Text(localized: .appUI.settings.webKitSitesOff)
			}
		}
		.settingsSiteFormSheet(.webKit, store: store)
	}
}

/// One listed site: a click opens it in the site form, and Remove.
private struct SettingsWebKitSiteRow: View {
	internal let site: String
	internal let onEdit: () -> Void
	internal let onRemove: () -> Void

	internal var body: some View {
		HStack(spacing: 8) {
			Button(action: onEdit) {
				HStack(spacing: 8) {
					Image(systemName: "safari")
						.foregroundStyle(.secondary)
						.accessibilityHidden(true)
					Text(site)
					Spacer(minLength: 8)
				}
				.settingsRow()
			}

			// The fill reaches the card's leading inset and stops before Remove.
			.buttonStyle(.settingsGroupRow(edges: .leading))
			.accessibilityHint(Text(localized: .appUI.settings.siteForm.editHint))
			Button(action: onRemove) {
				Image(systemName: "minus.circle")
			}
			.buttonStyle(.borderless)
			.help(String.localized(.appUI.settings.webKitSiteRemove(site)))
			.accessibilityLabel(Text(localized: .appUI.settings.webKitSiteRemove(site)))
		}
	}
}

/// The protected-video choices remembered with "Don't ask again on this website" (DEV-1519), each
/// profile's own: change a site's player, or Remove it to be asked again.
private struct SettingsProtectedVideoSitesView: View {
	internal let store: StoreOf<SettingsAdvanced>
	internal let organization: BrowserOrganization

	internal var body: some View {
		let profiles = organization.profiles.filter { !store.protectedVideo[$0.id].isEmpty }
		if !profiles.isEmpty {
			SettingsSection(
				String.localized(.appUI.settings.protectedVideoSites),
				caption: String.localized(.appUI.settings.protectedVideoSitesExplanation)
			) {
				ForEach(profiles) { profile in
					ForEach(store.protectedVideo[profile.id].sorted, id: \.site) { entry in
						row(entry.site, entry.player, in: profile, showsProfile: organization.profiles.count > 1)
					}
				}
			}
		}
	}

	private func row(
		_ site: String,
		_ player: ProtectedVideoPlayer,
		in profile: Profile,
		showsProfile: Bool
	) -> some View {
		HStack(spacing: 8) {
			Image(systemName: "play.tv")
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(site)
				if showsProfile {
					Text(profile.name)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
			Spacer(minLength: 8)
			Picker(
				site,
				selection: Binding(
					get: { player },
					set: { store.send(.ui(.protectedVideoSite(profile.id, site: site, $0))) }
				)
			) {
				Text(localized: .appUI.settings.protectedVideoWebKit)
					.tag(ProtectedVideoPlayer.webKit)
				Text(localized: .appUI.settings.protectedVideoWidevine)
					.tag(ProtectedVideoPlayer.widevine)
			}
			.labelsHidden()
			.fixedSize()
			Button {
				store.send(.ui(.protectedVideoSite(profile.id, site: site, nil)))
			} label: {
				Image(systemName: "minus.circle")
			}
			.buttonStyle(.borderless)
			.help(String.localized(.appUI.settings.webKitSiteRemove(site)))
			.accessibilityLabel(Text(localized: .appUI.settings.webKitSiteRemove(site)))
		}
		.settingsRow()
	}
}
