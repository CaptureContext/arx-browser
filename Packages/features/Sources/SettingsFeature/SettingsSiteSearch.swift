import AppUI
import SwiftUI

/// The search on the site list pages, WebKit sites and Sites kept loaded (DEV-1557): it keeps the
/// sites whose address has every word of the query, ignoring case and accents. A kept-loaded site
/// is also found by its profile's name.
internal enum SettingsSiteSearch {
	internal static func isEmpty(_ query: String) -> Bool {
		query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	/// The sites `query` finds, in their order; every site for an empty query.
	internal static func sites(
		_ sites: [String],
		matching query: String,
		owner: String? = nil
	) -> [String] {
		let words = SettingsSearchEntry.fold(query).split(whereSeparator: \.isWhitespace)
		guard !words.isEmpty else { return sites }

		let owner = owner.map(SettingsSearchEntry.fold)
		return sites.filter { site in
			let site = SettingsSearchEntry.fold(site)
			return words.allSatisfy { word in site.contains(word) || owner?.contains(word) == true }
		}
	}

	/// What the list shows when the search finds no site.
	internal static var noMatches: some View {
		Text(localized: .appUI.settings.siteListNoMatches)
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity, minHeight: 48)
	}
}
