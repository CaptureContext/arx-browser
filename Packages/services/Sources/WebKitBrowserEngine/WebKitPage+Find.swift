import BrowserCore
import WebKit

// MARK: - Find in page

extension WebKitPage {
	public func find(
		_ text: String,
		forward: Bool
	) async {
		let configuration = WKFindConfiguration()
		configuration.backwards = !forward
		configuration.caseSensitive = false
		configuration.wraps = true
		let found = (try? await webView.find(text, configuration: configuration))?.matchFound ?? false

		// WebKit tells whether there's a match, not how many.
		navigation.findResult = found ? .init(matches: 1, active: 1) : .init(matches: 0, active: 0)
		onNavigation?(navigation)
	}

	public func stopFind() {
		navigation.findResult = nil
		onNavigation?(navigation)
	}
}
