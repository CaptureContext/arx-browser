import AppUI
import BrowserCore
import SwiftUI
import _ComposableArchitecture

/// Settings › Advanced › Sites kept loaded, the sites that never unload (DEV-932), on a page of
/// their own (DEV-1114): each profile's own list and Add Site…. Add Site… and a click on a site
/// open the site form, which also chooses the profile when there's more than one (DEV-1001).
/// Keep pinned tabs loaded stays in the pane, beside the row that opens this page. The search in
/// the page's bar narrows the list to the sites, or the profiles, it names (DEV-1557).
internal struct SettingsKeptLoadedSitesView: View {
	internal let store: StoreOf<SettingsFeature>
	internal let organization: BrowserOrganization
	internal let query: String

	@Environment(\.settingsToolbarAdd)
	private var addsFromToolbar

	internal init(
		store: StoreOf<SettingsFeature>,
		organization: BrowserOrganization,
		query: String = ""
	) {
		self.store = store
		self.organization = organization
		self.query = query
	}

	internal var body: some View {
		SettingsSection(caption: String.localized(.appUI.settings.keptLoadedSitesExplanation)) {
			ForEach(organization.profiles) { profile in
				ForEach(SettingsSiteSearch.sites(profile.keptLoadedSites ?? [], matching: query, owner: profile.name), id: \.self) { site in
					siteRow(site, in: profile)
				}
			}
			if !SettingsSiteSearch.isEmpty(query), !hasMatches {
				SettingsSiteSearch.noMatches
			}
			if !addsFromToolbar {
				HStack {
					Button(String.localized(.appUI.settings.siteForm.addButton), systemImage: "plus") {
						store.send(.advanced(.ui(.siteDraft(.new(.keptLoaded, profileID: organization.profiles.first?.id)))))
					}
					.disabled(organization.profiles.isEmpty)
					Spacer()
				}
				.settingsRow()
			}
		} footer: {
			if let error = store.organization.organizationError {
				Text(error)
			}
		}
		.disabled(store.organization.isManagingOrganization)
		.settingsSiteFormSheet(
			.keptLoaded,
			store: store.scope(state: \.advanced, action: \.advanced),
			profiles: Array(organization.profiles)
		)
	}

	private var hasMatches: Bool {
		organization.profiles.contains { profile in
			!SettingsSiteSearch.sites(profile.keptLoadedSites ?? [], matching: query, owner: profile.name).isEmpty
		}
	}

	/// A click opens the site in the form; Remove takes it off the list.
	private func siteRow(
		_ site: String,
		in profile: Profile
	) -> some View {
		HStack(spacing: 8) {
			Button {
				store.send(.advanced(.ui(.siteDraft(.edit(.keptLoaded, site: site, profileID: profile.id)))))
			} label: {
				HStack(spacing: 12) {
					VStack(alignment: .leading, spacing: 2) {
						Text(site)
						if organization.profiles.count > 1 {
							Text(profile.name)
								.font(SettingsTypography.caption)
								.foregroundStyle(.secondary)
						}
					}
					Spacer(minLength: 12)
				}
				.settingsRow()
			}

			// The fill reaches the card's leading inset and stops before Remove.
			.buttonStyle(.settingsGroupRow(edges: .leading))
			.accessibilityHint(Text(localized: .appUI.settings.siteForm.editHint))
			Button(String.localized(.appUI.settings.keptLoadedSiteRemove)) {
				store.send(.organization(.ui(.changeOrganization(.setKeptLoadedSite(profile.id, site: site, kept: false)))))
			}
		}
	}
}
