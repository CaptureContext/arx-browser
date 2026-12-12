import AppUI
import CustomDump
import Foundation
import Testing

/// DEV-1534: Peeks open over one another, page → Peek → Peek → Peek, each inset from the page of
/// the one below by the first card's rule, while the pane leaves each a usable page.
internal struct PeekNestingMetricsTests {
	@Test(arguments: [
		(width: 700, depth: 1),
		(width: 900, depth: 2),
		(width: 1_000, depth: 3),
		(width: 1_440, depth: 3),
		(width: 2_560, depth: 3),
	] as [(width: CGFloat, depth: Int)])
	internal func aPaneFitsAsManyLevelsAsItsWidthAllows(width: CGFloat, depth: Int) {
		let card = BrowserMetrics.Peek.frame(inPane: CGRect(x: 0, y: 0, width: width, height: 800))
		#expect(BrowserMetrics.Peek.depth(fittingFirstCard: card) == depth, "\(width)")
	}

	@Test
	internal func neverMoreThanThreeAndNoneWithoutRoom() {
		expectNoDifference(BrowserMetrics.Peek.maximumDepth, 3)
		let huge = BrowserMetrics.Peek.frame(inPane: CGRect(x: 0, y: 0, width: 10_000, height: 2_000))
		expectNoDifference(BrowserMetrics.Peek.depth(fittingFirstCard: huge), 3)
		expectNoDifference(BrowserMetrics.Peek.depth(fittingFirstCard: .zero), 0)
	}

	/// Each level sits inside the page of the one below, by the first card's rule, keeping the
	/// height, so its buttons stay inside the card below too.
	@Test(arguments: [900, 1_280, 1_920] as [CGFloat])
	internal func eachLevelIsInsetFromThePageBelow(width: CGFloat) {
		let pane = CGRect(x: 40, y: 10, width: width, height: 800)
		var card = BrowserMetrics.Peek.frame(inPane: pane)
		for _ in 1 ..< BrowserMetrics.Peek.maximumDepth {
			let below = card
			card = BrowserMetrics.Peek.nestedFrame(over: below)
			expectNoDifference(card, BrowserMetrics.Peek.frame(inPane: BrowserMetrics.Peek.page(inCard: below)))
			#expect(card.minX > below.minX)
			#expect(card.maxX < below.maxX)
			expectNoDifference(card.height, below.height)
		}
	}
}
