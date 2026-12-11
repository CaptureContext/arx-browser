import BrowserCore
import ChromiumEngine

/// Transparent pages (DEV-1505) on Chromium pages: the page draws no base color of its own, and
/// its document-start script clears the page's ground (`TransparentPageStyles`), so the page card
/// behind it shows through. An engine without `ArxEngineSetPageTransparentBackground` gets
/// neither: clearing the ground over Chromium's white base would put a dark page's light text on
/// white.
extension ChromiumBrowserEngine {
	/// Whether pages are transparent: the flag is on and the engine can draw them so.
	internal var transparentPagesAreActive: Bool {
		transparentPagesAreOn && runtime.supportsTransparentBackgrounds
	}

	/// Gives the tab's page no base color while transparent pages are on.
	internal func applyTransparentBackground(to id: Tab.ID) {
		guard transparentPagesAreActive, let page = chromiumPage(id) else { return }

		runtime.setTransparentBackground(true, on: page)
	}
}
