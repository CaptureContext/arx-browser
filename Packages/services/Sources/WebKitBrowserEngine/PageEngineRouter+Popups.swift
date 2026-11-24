import BrowserCore
import Foundation
import WebKit

// MARK: - Pop-ups (DEV-1365)

extension PageEngineRouter {
	/// Keeps a pop-up's view until the tab for its address adopts it. One the app never opens a
	/// tab for is let go after `popupAdoptionLimit`: it stops, and the opener sees it closed.
	internal func holdPopup(
		_ view: WebKitPageView,
		at url: URL,
		profileID: Profile.ID
	) {
		addPendingPopup(view, at: url, profileID: profileID)
		let limit = popupAdoptionLimit
		Task { [weak self, weak view] in
			try? await Task.sleep(for: limit)
			guard let self, let view, self.removePendingPopup(view) else { return }
			view.stopLoading()
		}
	}
}
