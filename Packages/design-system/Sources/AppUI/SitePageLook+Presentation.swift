import BrowserCore
import Foundation

extension SitePageLook {
	/// Dark, Light or Transparent, as the site menu's Page look lists it (DEV-1505 round 3).
	public var title: String {
		switch self {
		case .dark: String.localized(.appUI.pageLook.dark)
		case .light: String.localized(.appUI.pageLook.light)
		case .transparent: String.localized(.appUI.pageLook.transparent)
		}
	}
}
