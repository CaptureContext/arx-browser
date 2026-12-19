import BrowserCore
import Foundation
import MainFeature
import _ComposableArchitecture

/// Dark pages and page looks (DEV-1020, DEV-1562): Settings' Website appearance and Transparent
/// websites, the Dark Page command and the site menu's switch, Page look and Transparency.
///
/// Settings knows what's available (`ARX_DARK_PAGES` and an engine that has them, an engine that
/// lightens too, `ARX_TRANSPARENT_PAGES`); every window offers the command and the switch while
/// Website appearance darkens sites, the Page look row while there are looks to choose, and the
/// Transparency row while transparent pages are on. The
/// app shell (`BrowserWindow.applyDarkPages`) sends the engine what to tone, since only it knows
/// whether Arx's windows are dark.
extension AppFeature.State {
	/// Dark pages are offered while they're available and Website appearance darkens sites,
	/// always or with the theme: what Dark pages' mode other than Off was.
	internal var darkPagesOffered: Bool {
		let appearance = settings.appearance
		return appearance.darkPagesAvailable && appearance.pageLook.available(appearance.pageLooks).darkPagesMode != .off
	}

	/// Every window's command context and site menu read the same value, including windows
	/// created after it changed.
	internal mutating func reconcileDarkPages() {
		let offered = darkPagesOffered
		if main.darkPagesOffered != offered { main.darkPagesOffered = offered }
		for id in windows.ids where windows[id: id]?.darkPagesOffered != offered {
			windows[id: id]?.darkPagesOffered = offered
		}
		// The site menu's Page look offers what this Arx can show, its Default following Website
		// appearance (DEV-1505 round 7, DEV-1562).
		let looks = settings.appearance.pageLooks
		if main.pageLooks != looks { main.pageLooks = looks }
		for id in windows.ids where windows[id: id]?.pageLooks != looks {
			windows[id: id]?.pageLooks = looks
		}
		let look = settings.appearance.pageLook
		if main.defaultPageLook != look { main.defaultPageLook = look }
		for id in windows.ids where windows[id: id]?.defaultPageLook != look {
			windows[id: id]?.defaultPageLook = look
		}
		let transparent = settings.appearance.general.transparentPagesByDefault
		if main.transparentPagesByDefault != transparent { main.transparentPagesByDefault = transparent }
		for id in windows.ids where windows[id: id]?.transparentPagesByDefault != transparent {
			windows[id: id]?.transparentPagesByDefault = transparent
		}
	}

	/// The Dark Page command: turns dark pages off for the target page's site in its profile, or
	/// back on. Ordinary windows' web pages only.
	internal func toggleDarkPage(for target: AppFeature.CommandTarget) -> OrganizationChange? {
		guard
			darkPagesOffered,
			case let .window(id, paneID) = target,
			let window = window(id),
			!window.isPrivate
		else { return nil }

		let pane = paneID ?? window.viewer.activePaneID
		let item = window.viewer.panes[id: pane]?.item ?? window.viewer.item
		guard
			let tab = item.tab,
			!tab.isChat,
			let url = item.navigation.url ?? workspace.tabs[id: tab.id]?.restoration.url,
			let site = KeptLoadedSite.site(of: url)
		else { return nil }

		let isOff = (workspace.profiles[id: tab.profileID]?.darkPagesOffSites ?? []).contains {
			KeptLoadedSite.matches(url, site: $0)
		}
		return .setDarkPageSite(tab.profileID, site: site, off: !isOff)
	}
}
