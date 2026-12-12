import BrowserCore
import ChromiumEngine

/// Transparent pages (DEV-1505) on Chromium pages. Blink paints every background color fainter,
/// by a factor of its own alpha (`translucent_backgrounds_overlay.py`), which the engine turns on
/// for `ARX_TRANSPARENT_PAGES` itself; the app gives each page a transparent base color, so the
/// faint root shows the page card behind it. Only on an engine that scales backgrounds: without
/// it, a page whose root paints nothing would show the window with nothing over it.
extension ChromiumBrowserEngine {
	/// Whether pages are transparent: the flag is on and the engine scales backgrounds and can
	/// clear a page's base color.
	internal var transparentPagesAreActive: Bool {
		transparentPagesAreOn && runtime.supportsTransparentBackgrounds && runtime.hasTranslucentBackgrounds
	}

	/// Gives the tab's page no base color while transparent pages are on.
	internal func applyTransparentBackground(to id: Tab.ID) {
		guard transparentPagesAreActive, let page = chromiumPage(id) else { return }

		runtime.setTransparentBackground(true, on: page)
	}
}
