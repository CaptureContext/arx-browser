import Foundation

/// `bool ArxEngineSetPageTransparentBackground(uint64_t page, bool transparent)` (DEV-1505): main
/// thread, once the engine runs. A transparent page draws no base color under its document, so
/// whatever the page leaves unpainted shows the view behind it; off, it draws white again. Applies
/// to the page's current document and every later one. False for an unknown page. Outside the ABI
/// table, like the other optional exports.
internal typealias ChromiumTransparentBackgroundFunction = @convention(c) (UInt64, Bool) -> Bool

internal let ChromiumTransparentBackgroundSymbol: String = "ArxEngineSetPageTransparentBackground"

/// `bool ArxEngineTranslucentBackgroundsEnabled(void)` (DEV-1505, 13 Dec): whether the engine's
/// pages paint their background colors fainter, Blink's `kArxTranslucentBackgrounds`, which the
/// engine turns on for `ARX_TRANSPARENT_PAGES`. Outside the ABI table.
internal typealias ChromiumTranslucentBackgroundsEnabledFunction = @convention(c) () -> Bool

internal let ChromiumTranslucentBackgroundsEnabledSymbol: String = "ArxEngineTranslucentBackgroundsEnabled"

extension ChromiumRuntime {
	/// Whether this engine can draw a page with no base color of its own (DEV-1505).
	public var supportsTransparentBackgrounds: Bool {
		optionalExports.transparentBackground != nil
	}

	/// Whether this engine's pages paint their background colors fainter (DEV-1505): it has the
	/// export, and `ARX_TRANSPARENT_PAGES` turned Blink's feature on as it started.
	public var hasTranslucentBackgrounds: Bool {
		state == .running && optionalExports.translucentBackgroundsEnabled?() == true
	}

	/// Sets whether `page` draws a base color under its document. False when the engine can't.
	@discardableResult
	public func setTransparentBackground(
		_ transparent: Bool,
		on page: ChromiumPage
	) -> Bool {
		guard
			state == .running,
			let set = optionalExports.transparentBackground,
			pages[page.id] === page,
			!page.isClosed
		else { return false }

		return set(page.id, transparent)
	}
}
