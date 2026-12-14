import BrowserCore
import ChromiumEngine

/// Dark pages (DEV-1020): Blink's forced darkening for sites without a dark look of their own.
///
/// The engine keeps one configuration. A page gets it as it's created, before its first site
/// loads: the default for new pages starts their blank document dark, and the page's own setting
/// carries its profile's sites, the ones it stays off on and the ones a page look keeps dark. A
/// change goes to every open page.
extension ChromiumBrowserEngine {
	/// Kept on an engine without dark pages too: transparent pages read the page looks and
	/// Website appearance from it (DEV-1505 round 7).
	internal func setDarkPages(_ configuration: DarkPagesConfiguration) {
		guard configuration != darkPages else { return }

		let wasActive = darkPages.isActive
		darkPages = configuration
		if runtime.supportsDarkPages {
			if configuration.isActive != wasActive {
				runtime.setDefaultDarkPages(enabled: configuration.isActive)
			}
			for id in openPageIDs {
				applyDarkPages(to: id)
			}
		}
		// A site turned off is Light, which transparent pages keep opaque (DEV-1505 round 3).
		transparentPageStylesChanged()
	}

	/// Gives the tab's page the current configuration with its profile's sites.
	internal func applyDarkPages(to id: Tab.ID) {
		guard
			runtime.supportsDarkPages,
			let page = chromiumPage(id),
			let profile = pageProfiles[id]
		else { return }

		// Sites a page look keeps dark go in the same list with a "+" (DEV-1505 round 3), which an
		// older engine reads as an off site no host matches.
		runtime.setDarkPages(
			page,
			enabled: darkPages.isActive,
			offSites: darkPages.offSites(for: profile) + darkPages.onSites(for: profile).map { "+" + $0 }
		)
	}
}
