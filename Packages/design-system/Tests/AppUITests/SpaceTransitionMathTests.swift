@testable import AppUI
import BrowserCore
import CoreGraphics
import Foundation
import QuartzCore
import Testing

/// DEV-1433: Lightweight and Magnetic are ported from Interspace (MIT). The expected numbers here
/// were printed by Interspace's own `TransitionMath.swift` and `Config.swift`, compiled unchanged,
/// so the port draws what Interspace draws.
@Suite
internal struct SpaceTransitionMathTests {
	private static let tolerance: CGFloat = 1e-9

	private static func near(
		_ value: CGFloat,
		_ expected: CGFloat
	) -> Bool {
		abs(value - expected) < tolerance
	}

	@Test(arguments: [
		(0.0, 0.0, 1.0),
		(0.1, 0.188614540466, 0.988683127572),
		(0.18, 0.5, 0.97),
		(0.25, 0.776963305898, 0.953382201646),
		(0.36, 1.0, 0.94),
		(0.5, 1.0, 0.94),
		(0.7, 0.925925925926, 0.944444444444),
		(0.9, 0.188614540466, 0.988683127572),
		(1.0, 0.0, 1.0),
		(1.3, 0.925925925926, 0.944444444444),
	] as [(CGFloat, CGFloat, CGFloat)])
	internal func lightweightEngagesAndScalesAsInterspace(
		progress: CGFloat,
		engage: CGFloat,
		scale: CGFloat
	) {
		#expect(abs(SpaceTransitionMath.engage(progress: progress) - engage) < 1e-11)
		#expect(abs(SpaceTransitionMath.scale(progress: progress) - scale) < 1e-11)
	}

	@Test(arguments: [
		(0.0, 0.0),
		(0.25, 0.075),
		(0.5, 0.15),
		(1.0, 0.3),
		(1.5, 0.3),
	] as [(CGFloat, CGFloat)])
	internal func dimmingIsInterspaces(
		offCentre: CGFloat,
		dim: CGFloat
	) {
		#expect(Self.near(SpaceTransitionMath.dim(offCentre: offCentre), dim))
	}

	/// Interspace's gap of 28 points on a 1200 point wide page area.
	@Test(arguments: [
		(-1.5, 0.78, -1.315),
		(-1.0, 0.78, -0.913333333333),
		(-0.6, 0.85744, -0.548),
		(-0.25, 0.965625, -0.228333333333),
		(0.0, 1.0, 0.0),
		(0.25, 0.965625, 0.228333333333),
		(0.5, 0.89, 0.456666666667),
		(0.75, 0.814375, 0.685),
		(1.0, 0.78, 0.913333333333),
		(2.0, 0.78, 1.716666666667),
	] as [(CGFloat, CGFloat, CGFloat)])
	internal func magneticScalesAndPlacesAsInterspace(
		offset: CGFloat,
		scale: CGFloat,
		position: CGFloat
	) {
		#expect(Self.near(SpaceTransitionMath.magneticScale(offset: offset), scale))
		#expect(abs(SpaceTransitionMath.magneticPosition(offset: offset, gap: 28.0 / 1200.0) - position) < 1e-11)
	}

	/// Two neighbours in Magnetic always have exactly the gap between their edges.
	@Test(arguments: [0.1, 0.3, 0.5, 0.8] as [CGFloat])
	internal func magneticNeighboursKeepTheGap(progress: CGFloat) {
		let width: CGFloat = 1000
		let cards = SpaceTransitionLayout.cards(style: .magnetic, progress: progress, direction: 1, width: width)
		let leavingEdge: CGFloat = cards.outgoing.translation + width * cards.outgoing.scale / 2
		let comingEdge: CGFloat = cards.incoming.translation - width * cards.incoming.scale / 2
		#expect(abs(comingEdge - leavingEdge - SpaceTransitionMath.gap) < 1e-9)
	}

	/// Every style starts with the page area where it rests and ends with the next one there, so
	/// the hand-off to the live page is exact.
	@Test(arguments: [SpaceTransitionStyle.scroll, .lightweight, .magnetic])
	internal func eachStyleBeginsAndEndsAtRest(style: SpaceTransitionStyle) {
		let width: CGFloat = 1200
		for direction: CGFloat in [1, -1] {
			// The page area beside the one at rest is wholly past the page card's edge.
			let start = SpaceTransitionLayout.cards(style: style, progress: 0, direction: direction, width: width)
			#expect(start.outgoing == .resting)
			#expect(start.incoming.translation * direction - width * start.incoming.scale / 2 > width / 2)
			let end = SpaceTransitionLayout.cards(style: style, progress: 1, direction: direction, width: width)
			#expect(end.incoming == .resting)
			#expect(end.outgoing.translation * direction + width * end.outgoing.scale / 2 < -width / 2)
		}
	}

	/// Scroll moves the page areas side by side, a page card's two margins apart, never scaled.
	@Test
	internal func scrollSlidesSideBySide() {
		let cards = SpaceTransitionLayout.cards(style: .scroll, progress: 0.25, direction: 1, width: 1000)
		#expect(cards.outgoing == .init(translation: -0.25 * 1016, scale: 1, dim: 0))
		#expect(cards.incoming == .init(translation: 0.75 * 1016, scale: 1, dim: 0))
	}

	/// Lightweight's page areas all have the same size at a moment, with a constant gap.
	@Test
	internal func lightweightKeepsTheGap() {
		let cards = SpaceTransitionLayout.cards(style: .lightweight, progress: 0.5, direction: -1, width: 1000)
		#expect(cards.outgoing.scale == cards.incoming.scale)
		#expect(Self.near(cards.outgoing.translation - cards.incoming.translation, 1000 * 0.94 + 28))
		#expect(Self.near(cards.outgoing.dim, 0.15))
	}

	/// 3 Dec 2026: a page area turns about the page card's centre, not its view's anchor, so the
	/// card's centre moves only by the translation and its corners by the scale too.
	@Test
	internal func aCardScalesAboutTheCentreItIsGiven() {
		let card = SpaceTransitionCard(translation: 30, scale: 0.5, dim: 0)
		let about = CATransform3DGetAffineTransform(card.transform(about: CGPoint(x: 100, y: 40)))
		#expect(CGPoint(x: 100, y: 40).applying(about) == CGPoint(x: 130, y: 40))
		#expect(CGPoint(x: 200, y: 80).applying(about) == CGPoint(x: 180, y: 60))
		#expect(CATransform3DEqualToTransform(SpaceTransitionCard.resting.transform(about: CGPoint(x: 9, y: 9)), CATransform3DIdentity))
	}

	/// 3 Dec 2026, Max: the page card is darker as the page area sets out and as at rest once the
	/// page coming in has arrived.
	@Test
	internal func theCardsDarknessFadesAsThePageArrives() {
		#expect(SpaceTransitionLayout.darkness(progress: 0) == SpaceTransitionLayout.arrivalDarkness)
		#expect(SpaceTransitionLayout.darkness(progress: 0.5) == SpaceTransitionLayout.arrivalDarkness / 2)
		#expect(SpaceTransitionLayout.darkness(progress: 1) == 0)
		#expect(SpaceTransitionLayout.darkness(progress: 1.04) == 0)
	}

	/// The darkness is set on its layers directly, and a landing's handed over as one animation.
	@MainActor
	@Test
	internal func theDarknessIsSetOnItsLayers() {
		let motion = BrowserPageAreaMotion()
		let layer = CALayer()
		motion.register(darkness: layer)
		motion.showDarkness(0.2)
		#expect(abs(layer.opacity - 0.2) < 0.0001)
		motion.playDarkness([0.25, 0.1, 0], duration: 0.3)
		#expect(layer.opacity == 0)
		#expect(layer.animation(forKey: "spaceTransitionDarkness") != nil)
		motion.showDarkness(0)
		#expect(layer.animation(forKey: "spaceTransitionDarkness") == nil)
	}

	@Test
	internal func reduceMotionMakesEveryStyleInstant() {
		for style in SpaceTransitionStyle.allCases {
			#expect(style.effective(reduceMotion: true) == .instant)
			#expect(style.effective(reduceMotion: false) == style)
		}
	}
}

/// DEV-1433: the sidebar's track positions as a transition between two spaces.
@Suite
internal struct SpaceTransitionPathTests {
	@Test
	internal func aSwipeHeadsForTheNeighbourItUncovers() {
		let right = SpaceTransitionPath.following(position: 1.3, from: 1, count: 4)
		#expect(right == .init(origin: 1, target: 2))
		#expect(abs(right.progress(at: 1.3) - 0.3) < 1e-12)
		#expect(right.direction == 1)
		let left = SpaceTransitionPath.following(position: 0.6, from: 1, count: 4)
		#expect(left == .init(origin: 1, target: 0))
		#expect(abs(left.progress(at: 0.6) - 0.4) < 1e-12)
		#expect(left.direction == -1)
	}

	/// Codex review, round 3: the give a little past the next stop still heads for that stop, held
	/// there, instead of turning toward the space after it.
	@Test
	internal func theGivePastAStopKeepsItsTarget() {
		let give = SpaceTransitionPath.following(position: 1.08, from: 0, count: 4)
		#expect(give == .init(origin: 0, target: 1))
		#expect(give.progress(at: 1.08) == 1)
		let back = SpaceTransitionPath.following(position: 1.92, from: 3, count: 4)
		#expect(back == .init(origin: 3, target: 2))

		// A swipe that caught a landing and went on is heading for the space after it.
		#expect(SpaceTransitionPath.following(position: 1.4, from: 0, count: 4).target == 2)
	}

	/// The give past either end has no space to show.
	@Test
	internal func pastEitherEndThereIsNoTarget() {
		#expect(SpaceTransitionPath.following(position: 3.1, from: 3, count: 4).target == 3)
		#expect(SpaceTransitionPath.following(position: -0.2, from: 0, count: 4).target == 0)
		#expect(SpaceTransitionPath.following(position: 2, from: 2, count: 4).direction == 0)
	}

	/// A slide passing several spaces, from the switcher or a shortcut, is one step between its ends.
	@Test
	internal func aSlideAcrossSeveralSpacesIsOneStep() {
		let path = SpaceTransitionPath(origin: 0, target: 3)
		#expect(path.progress(at: 0) == 0)
		#expect(path.progress(at: 1.5) == 0.5)
		#expect(path.progress(at: 3) == 1)
		#expect(path.progress(at: 3.04) == 1)
	}
}

/// DEV-1433: what the sidebar's track tells a window's page area, as a surface of the track.
@MainActor
@Suite
internal struct SidebarPageTransitionTests {
	private static let spaces: [UUID] = (0..<3).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", $0))! }

	private final class Recorder: SidebarPageTransitionRenderer {
		var steps: [SidebarPageTransitionStep] = []

		func pageTransition(_ step: SidebarPageTransitionStep) {
			steps.append(step)
		}
	}

	private static func transition() -> (SidebarPageTransition, Recorder) {
		let transition = SidebarPageTransition()
		let recorder = Recorder()
		transition.renderer = recorder
		transition.spaceIDs = spaces
		transition.rest(at: 1)
		return (transition, recorder)
	}

	@Test
	internal func atRestNothingMoves() {
		let (transition, recorder) = Self.transition()
		transition.rest(at: 1)
		transition.play(positions: [1, 1, 1], every: 1.0 / 120)
		#expect(recorder.steps.isEmpty)
	}

	/// Fingers move the page area a frame at a time, and back again cancels.
	@Test
	internal func aSwipeFollowsTheFingersAndCanBeReversed() {
		let (transition, recorder) = Self.transition()
		transition.show(position: 1.25)
		transition.show(position: 1.125)
		transition.play(positions: [1.125, 1.0625, 1], every: 0.5)
		transition.rest(at: 1)
		let a = Self.spaces[1]
		let b = Self.spaces[2]
		#expect(recorder.steps == [
			.show(from: a, to: b, direction: 1, progress: 0.25),
			.show(from: a, to: b, direction: 1, progress: 0.125),
			.play(from: a, to: b, direction: 1, progresses: [0.125, 0.0625, 0], interval: 0.5),
			.rest(from: a, space: a),
		])
	}

	/// Codex review, round 1: a slide that ends on Create a Space, past the last space, still
	/// ends the transition it began.
	@Test
	internal func restingOnNoSpaceEndsTheTransition() {
		let (transition, recorder) = Self.transition()
		transition.play(positions: [1, 1.5, 2], every: 0.5)
		transition.rest(at: 3)
		#expect(recorder.steps.last == .rest(from: Self.spaces[1], space: Self.spaces[1]))
	}

	/// A key or a switcher button hands over a landing to another space.
	@Test
	internal func aKeyOrAButtonLandsOnTheSpace() {
		let (transition, recorder) = Self.transition()
		transition.play(positions: [1, 0.5, 0], every: 0.5)
		transition.rest(at: 0)
		let a = Self.spaces[1]
		let b = Self.spaces[0]
		#expect(recorder.steps == [
			.play(from: a, to: b, direction: -1, progresses: [0, 0.5, 1], interval: 0.5),
			.rest(from: a, space: b),
		])

		// The next one sets out from where it landed.
		transition.show(position: 0.5)
		#expect(recorder.steps.last == .show(from: b, to: a, direction: 1, progress: 0.5))
	}
}
