import AppKit
import SwiftUI
import Testing

@testable import AppUI

/// 12 Dec 2026, Max: a fresh Peek "still looks hella gray", and "for viewports or pages ...
/// nothing here ... should be just a solid color". A card's ground is the page's glass
/// (`BrowserPageGround`); what draws the card around its page, its shadow and outline, puts no
/// solid colour under it.
@MainActor
@Suite(.renderTurn)
internal struct PageGroundGlassTests {
	/// The middle pixel's opacity of `view`, 200 points square, drawn by a hosting view.
	private static func middleAlpha(_ view: some View) throws -> CGFloat {
		let host = NSHostingView(rootView: view.frame(width: 200, height: 200))
		host.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
		host.layoutSubtreeIfNeeded()
		let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
		host.cacheDisplay(in: host.bounds, to: rep)
		return try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)).alphaComponent
	}

	@Test(arguments: [ColorScheme.light, .dark])
	internal func aPeeksCardPutsNothingUnderItsPage(colorScheme: ColorScheme) throws {
		let alpha = try Self.middleAlpha(
			Color.clear
				.browserPeekPageWindow()
				.environment(\.colorScheme, colorScheme)
		)
		#expect(alpha < 0.01)
	}
}
