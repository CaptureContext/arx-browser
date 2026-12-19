import BrowserCore
import Foundation

extension SitePageLook {
	/// The look's name, as the site menu's Page look and Settings' Website appearance list it
	/// (DEV-1505 round 3, DEV-1562).
	public var title: String {
		switch self {
		case .original: String.localized(.appUI.pageLook.original)
		case .dark: String.localized(.appUI.pageLook.dark)
		case .light: String.localized(.appUI.pageLook.light)
		case .system: String.localized(.appUI.pageLook.system)
		case .transparent: String.localized(.appUI.pageLook.transparent)
		case .transparentDark: String.localized(.appUI.pageLook.transparentDark)
		case .transparentLight: String.localized(.appUI.pageLook.transparentLight)
		}
	}
}
