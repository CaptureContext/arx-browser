import BrowserCore
import WebKit

// MARK: - Zoom

extension WebKitPage {
	/// The page's zoom factor, 1 being 100%.
	public var zoom: Double { Double(webView.pageZoom) }

	/// Steps the page's zoom through Chrome's levels and the profile's default, as Chromium pages
	/// do, and returns the factor it set. Actual Size returns to the default. The router
	/// remembers it for the site (DEV-1360).
	@discardableResult
	public func zoom(
		_ step: PageZoom,
		default defaultFactor: Double = 1
	) -> Double {
		let factor = step.factor(from: zoom, default: defaultFactor) ?? defaultFactor
		setZoom(factor)
		return factor
	}

	/// Sets the page's zoom, leaving it alone when it's already there, so the page doesn't lay
	/// out again for nothing.
	internal func setZoom(_ factor: Double) {
		guard
			factor.isFinite,
			SiteSettings.zoomRange.contains(factor),
			!SiteSettings.sameZoom(zoom, factor)
		else { return }

		webView.pageZoom = CGFloat(factor)
	}

	/// Applies the zoom the profile's site settings give the page's address, when they're known
	/// (DEV-1360): as each document commits, and when the settings change.
	internal func applySiteZoom() {
		guard
			let url = webView.url,
			let factor = siteZoom?(url)
		else { return }

		setZoom(factor)
	}
}
