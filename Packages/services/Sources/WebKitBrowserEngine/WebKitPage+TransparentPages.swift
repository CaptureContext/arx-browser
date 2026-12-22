import AppKit
import ElementPicker
import Foundation
import WebKit

// MARK: - Transparent pages (DEV-1505)

/// Transparent pages on a WebKit page: the view draws no background of its own, and a user script
/// in the page's `arx-scripts` world clears the page's ground as each top-level document starts
/// (`TransparentPageStyles`), so the page card behind it shows through.
extension WebKitPage {
	/// Makes the page transparent. A pop-up shares its opener's scripts, which have it already.
	internal func makeTransparent() {
		// macOS's WKWebView has no public switch for its background; `drawsBackground` is the
		// key AppKit apps have long set, answered by `-[WKWebView _setDrawsBackground:]`.
		if webView.responds(to: NSSelectorFromString("_setDrawsBackground:")) {
			webView.setValue(false, forKey: "drawsBackground")
		}

		let controller = webView.configuration.userContentController
		let source = TransparentPageStyles.documentStartScript
		guard !controller.userScripts.contains(where: { $0.source == source }) else { return }

		controller.addUserScript(WKUserScript(
			source: source,
			injectionTime: .atDocumentStart,
			forMainFrameOnly: true,
			in: Self.scriptWorld
		))
		// Opaque until the router gives it its profile's sites (23 Dec 2026): a private page never
		// gets them, and must not fade everywhere.
		setBoosts([:], page: .init(isOpaque: true))
	}
}
