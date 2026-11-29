import BrowserCore
import Testing

@testable import AppUI

/// In dark mode the empty page sits darker than the window around it, where a page would be
/// lighter (26 Nov 2026); in light mode it keeps the page's stops.
@Suite
internal struct EmptyPageColorsTests {
	@Test(arguments: [ChromeTint.default, ChromeTint(hue: 0.95, intensity: 1)])
	internal func aDarkEmptyPageIsDarkerThanTheWindowAndAPage(tint: ChromeTint) {
		let empty = EmptyPageColors.darkPage(tint)
		let window = ChromePalette(tint: tint, surface: .sidebar, isDark: true)
		let page = ChromePalette(tint: tint, surface: .page, isDark: true)

		#expect(empty.top.luma < window.top.luma)
		#expect(empty.bottom.luma < window.bottom.luma)
		#expect(empty.top.luma < page.top.luma)
		#expect(empty.bottom.luma < page.bottom.luma)
	}
}
