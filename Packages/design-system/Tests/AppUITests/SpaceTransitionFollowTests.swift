import CoreGraphics
import SwiftUI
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

	/// DEV-1517: the Peek leaving moves with the page area leaving, the one coming back with the
	/// page area coming in, and any other rests in its place.
	@Test
	@MainActor
	internal func eachFollowerHasItsOwnPageArea() {
		let motion = BrowserPageAreaMotion()
		motion.outgoing = Self.cards[1]
		motion.incoming = Self.cards[2]
		#expect(motion.card(for: .outgoing) == Self.cards[1])
		#expect(motion.card(for: .incoming) == Self.cards[2])
		#expect(motion.card(for: .none) == .resting)
	}

	/// DEV-1508: while the pages move, what follows them is clipped where they are and left out
	/// under a floating sidebar, which the pages go under; at rest nothing is clipped.
	@Test
	internal func aFloatingSidebarIsLeftOutOfTheClip() {
		let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
		let pages = CGRect(x: 0, y: 0, width: 1200, height: 800)
		let sidebar = BrowserFloatingSidebarFrame(rect: CGRect(x: 8, y: 8, width: 280, height: 784), cornerRadius: 12)
		let clip = PageAreaFollowingClip(rect: pages, cutOut: sidebar).path(in: bounds)
		#expect(!clip.contains(CGPoint(x: 150, y: 400), eoFill: true))
		#expect(clip.contains(CGPoint(x: 600, y: 400), eoFill: true))
		#expect(clip.contains(CGPoint(x: 4, y: 400), eoFill: true))

		// Docked, the pages' own place keeps it off the sidebar.
		let docked = PageAreaFollowingClip(rect: CGRect(x: 300, y: 0, width: 900, height: 800), cutOut: nil).path(in: bounds)
		#expect(!docked.contains(CGPoint(x: 150, y: 400), eoFill: true))
		#expect(docked.contains(CGPoint(x: 600, y: 400), eoFill: true))

		let resting = PageAreaFollowingClip(rect: nil, cutOut: sidebar).path(in: bounds)
		#expect(resting.contains(CGPoint(x: 150, y: 400), eoFill: true))
	}
}
