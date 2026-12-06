import BrowserCore
import Foundation

extension AutomationSaveFolder {
	/// The folder's name, as Settings and the approval prompt show it (DEV-1461).
	public var title: String {
		switch self {
		case .downloads: String.localized(.appUI.automation.saveFolder.downloads)
		case .temporary: String.localized(.appUI.automation.saveFolder.temporary)
		case .chosen: String.localized(.appUI.automation.saveFolder.chosen)
		}
	}
}
