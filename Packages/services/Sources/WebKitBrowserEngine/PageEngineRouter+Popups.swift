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
		// Until a page adopts it, a holder hears its `window.close()`, which the tab then gets.
		let holder = PendingPopup()
		view.uiDelegate = holder
		addPendingPopup(view, at: url, profileID: profileID, holder: holder)
		let limit = popupAdoptionLimit
		Task { [weak self, weak view] in
			try? await Task.sleep(for: limit)
			guard let self, let view, self.removePendingPopup(view) else { return }
			view.stopLoading()
		}
	}

	/// The profile's content rules, before WebKit loads anything in the pop-up's own content.
	internal func contentRulesForPopup(
		_ view: WebKitPageView,
		at url: URL,
		profileID: Profile.ID
	) {
		pages.contentRules?.apply(
			to: view.configuration.userContentController,
			profile: profileID,
			for: url
		)
	}
}

/// A pop-up's delegate until a page adopts it (DEV-1365): it notes a `window.close()`.
@MainActor
internal final class PendingPopup: NSObject, WKUIDelegate {
	internal private(set) var closeRequested: Bool = false

	internal func webViewDidClose(_ webView: WKWebView) {
		closeRequested = true
	}
}
