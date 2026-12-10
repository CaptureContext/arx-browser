import CoreGraphics
import Testing

@testable import AppUI

/// DEV-1508: a Peek follows its page area's landing from the main thread while the render server
/// moves the pages through the same keyframes. Stepped to the nearest keyframe, the Peek moved on
/// a path of its own beside its page; between two keyframes it's where the pages are.
@Suite
internal struct SpaceTransitionFollowTests {
	private static let cards: [SpaceTransitionCard] = [
		.init(translation: 0, scale: 1, dim: 0),
		.init(translation: -100, scale: 0.9, dim: 0.1),
		.init(translation: -300, scale: 0.8, dim: 0.2),
	]

	@Test
	internal func betweenTwoKeyframesTheCardIsWhereTheRenderServerDrawsIt() {
		let card = SpaceTransitionCard.interpolated(Self.cards, elapsed: 0.025, every: 0.1)
		#expect(abs(card.translation - -25) < 0.0001)
		#expect(abs(card.scale - 0.975) < 0.0001)
		#expect(abs(card.dim - 0.025) < 0.0001)

		let later = SpaceTransitionCard.interpolated(Self.cards, elapsed: 0.15, every: 0.1)
		#expect(abs(later.translation - -200) < 0.0001)
		#expect(abs(later.scale - 0.85) < 0.0001)
	}

	@Test
	internal func beforeAndAfterTheLandingTheCardIsAtItsEnds() {
		#expect(SpaceTransitionCard.interpolated(Self.cards, elapsed: -1, every: 0.1) == Self.cards[0])
		#expect(SpaceTransitionCard.interpolated(Self.cards, elapsed: 0.2, every: 0.1) == Self.cards[2])
		#expect(SpaceTransitionCard.interpolated(Self.cards, elapsed: 5, every: 0.1) == Self.cards[2])
		#expect(SpaceTransitionCard.interpolated([], elapsed: 0.1, every: 0.1) == .resting)
	}
}
