import AppKit
import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import CustomDump
import Foundation
import MainFeature
import PeekFeature
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature
@testable import AppUI

/// DEV-1425: a trackpad pinch over a Peek. Fingers apart grow the card and open it as a tab,
/// fingers together shrink and fade it and close it, each behind its own feature flag, and a
/// pinch in a direction that's off stays the page's own zoom.
@MainActor
@Suite(.renderTurn, .dependencies, .serialized)
internal struct PeekPinchTests {
	private typealias Metrics = BrowserMetrics.Peek.Pinch

	// MARK: - Thresholds

	@Test
	internal func pinchingApartPastTheThresholdOpensAsATab() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: 0.1, at: 0.1), true)
		expectNoDifference(pinch.changed(magnification: 0.06, at: 0.6), true)
		#expect(pinch.scale >= Metrics.expandThreshold)
		expectNoDifference(pinch.ended(isCancelled: false, at: 0.61), .expand)
		expectNoDifference(pinch.phase, .idle)
	}

	@Test
	internal func pinchingApartALittleSpringsBack() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: 0.08, at: 1), true)
		#expect(pinch.scale < Metrics.expandThreshold)
		expectNoDifference(pinch.ended(isCancelled: false, at: 1.01), .springBack)

		// Where the fingers left it, for the card to settle from.
		expectNoDifference(pinch.scale, 1.08)
	}

	@Test
	internal func aFastReleaseApartOpensAsATabBeforeTheThreshold() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: 0.06, at: 0.02), true)
		#expect(pinch.scale < Metrics.expandThreshold)
		#expect(pinch.velocity >= Metrics.expandFlickVelocity)
		expectNoDifference(pinch.ended(isCancelled: false, at: 0.03), .expand)

		// Fingers that rested before lifting weren't flicking (the review round).
		var rested = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(rested.changed(magnification: 0.06, at: 0.02), true)
		expectNoDifference(rested.ended(isCancelled: false, at: 0.02 + Metrics.flickWindow + 0.05), .springBack)

		// The same distance, slowly, doesn't; nor a flick that has barely moved.
		expectNoDifference(BrowserPeekPinch.outcome(scale: 1.06, velocity: 0.2), .springBack)
		expectNoDifference(BrowserPeekPinch.outcome(scale: 1.01, velocity: 5), .springBack)
	}

	@Test
	internal func pinchingTogetherPastTheThresholdCloses() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: -0.1, at: 0.2), true)
		expectNoDifference(pinch.changed(magnification: -0.12, at: 0.6), true)
		#expect(pinch.scale <= Metrics.dismissThreshold)
		expectNoDifference(pinch.ended(isCancelled: false, at: 0.61), .dismiss)
	}

	@Test
	internal func pinchingTogetherALittleSpringsBackHoweverFast() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: -0.1, at: 0.01), true)
		#expect(pinch.scale > Metrics.dismissThreshold)
		expectNoDifference(pinch.ended(isCancelled: false, at: 0.02), .springBack)
	}

	@Test
	internal func aCancelledPinchSpringsBackWhereverItWas() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: 0.4, at: 0.5), true)
		expectNoDifference(pinch.ended(isCancelled: true, at: 0.51), .springBack)
	}

	@Test
	internal func thePinchFollowsTheFingersBothWays() async throws {
		var pinch = Self.pinch(expand: true, dismiss: true)
		expectNoDifference(pinch.changed(magnification: 0.2, at: 0.2), true)
		expectNoDifference(pinch.changed(magnification: -0.3, at: 0.6), true)
		#expect(pinch.scale < 1)
		expectNoDifference(pinch.changed(magnification: -0.9, at: 0.9), true)
		expectNoDifference(pinch.scale, Metrics.minimumScale)
	}

	// MARK: - Flags

	@Test
	internal func withBothFlagsOffEveryPinchIsThePages() async throws {
		var pinch = Self.pinch(expand: false, dismiss: false)
		expectNoDifference(pinch.phase, .passing)
		expectNoDifference(pinch.changed(magnification: 0.3, at: 0.2), false)
		expectNoDifference(pinch.changed(magnification: -0.6, at: 0.4), false)
		expectNoDifference(pinch.scale, 1)
		expectNoDifference(pinch.ended(isCancelled: false, at: 0.41), nil)
	}

	@Test
	internal func withExpandOffAPinchApartIsThePagesAndOneTogetherStillCloses() async throws {
		var apart = Self.pinch(expand: false, dismiss: true)
		expectNoDifference(apart.changed(magnification: 0, at: 0.05), false, "no movement yet decides nothing")
		expectNoDifference(apart.phase, .undecided)
		expectNoDifference(apart.changed(magnification: 0.2, at: 0.1), false)
		expectNoDifference(apart.phase, .passing)

		// The page keeps the whole gesture, whichever way it goes next.
		expectNoDifference(apart.changed(magnification: -0.5, at: 0.3), false)
		expectNoDifference(apart.scale, 1)
		expectNoDifference(apart.ended(isCancelled: false, at: 0.31), nil)

		var together = Self.pinch(expand: false, dismiss: true)
		expectNoDifference(together.changed(magnification: -0.25, at: 0.4), true)
		expectNoDifference(together.ended(isCancelled: false, at: 0.41), .dismiss)

		// Reversed past where it began, the card stops at its own size.
		var reversed = Self.pinch(expand: false, dismiss: true)
		expectNoDifference(reversed.changed(magnification: -0.1, at: 0.2), true)
		expectNoDifference(reversed.changed(magnification: 0.5, at: 0.6), true)
		expectNoDifference(reversed.scale, 1)
		expectNoDifference(reversed.ended(isCancelled: false, at: 0.61), .springBack)
	}

	@Test
	internal func withDismissOffAPinchTogetherIsThePagesAndOneApartStillOpens() async throws {
		var together = Self.pinch(expand: true, dismiss: false)
		expectNoDifference(together.changed(magnification: -0.3, at: 0.2), false)
		expectNoDifference(together.phase, .passing)
		expectNoDifference(together.ended(isCancelled: false, at: 0.21), nil)

		var apart = Self.pinch(expand: true, dismiss: false)
		expectNoDifference(apart.changed(magnification: 0.2, at: 0.4), true)
		expectNoDifference(apart.ended(isCancelled: false, at: 0.41), .expand)

		var reversed = Self.pinch(expand: true, dismiss: false)
		expectNoDifference(reversed.changed(magnification: 0.1, at: 0.2), true)
		expectNoDifference(reversed.changed(magnification: -0.5, at: 0.6), true)
		expectNoDifference(reversed.scale, 1)
	}

	/// On by default since 29 Nov 2026; each can still be turned off on its own.
	@Test
	internal func theGestureFlagsAreOnUntilTurnedOff() async throws {
		let defaults = try #require(UserDefaults(suiteName: "PeekPinchTests.\(UUID())"))
		var allowed = PeekPinchFlags.allowed(environment: [:], defaults: defaults)
		#expect(allowed.expand && allowed.dismiss)

		FeatureFlag.peekPinchDismiss.set(false, defaults: defaults)
		allowed = PeekPinchFlags.allowed(environment: [:], defaults: defaults)
		#expect(allowed.expand && !allowed.dismiss)

		FeatureFlag.peekPinchDismiss.set(true, defaults: defaults)
		FeatureFlag.peekPinchExpand.set(false, defaults: defaults)
		allowed = PeekPinchFlags.allowed(environment: [:], defaults: defaults)
		#expect(!allowed.expand && allowed.dismiss)

		// Neither waits for a relaunch, and the loading blur starts on.
		#expect(!FeatureFlag.peekPinchExpand.needsRelaunch && !FeatureFlag.peekPinchDismiss.needsRelaunch)
		#expect(FeatureFlag.peekLoadingBlur.isOn(environment: [:], defaults: defaults))
	}

	// MARK: - The card

	/// One scale drives the card (29 Nov 2026): apart, its page window grows from the card to the
	/// tab's page, its corners become the page card's, and its buttons and shadow fade; together,
	/// the whole card shrinks about its page and fades.
	@Test
	internal func theCardsPageWindowGrowsToTheTabsPageAndTheCardShrinksAboutItsCentre() async throws {
		let card = CGRect(x: 100, y: 10, width: 800, height: 600)
		let expanded = CGRect(x: 20, y: 10, width: 1000, height: 600)
		func appearance(_ scale: CGFloat) -> BrowserPeekPinch.Appearance {
			BrowserPeekPinch.appearance(cardPage: card, expandedPage: expanded, scale: scale)
		}

		let rest = appearance(1)
		expectNoDifference(rest.pageWindow, card)
		expectNoDifference(rest.cornerRadius, BrowserMetrics.Peek.cornerRadius)
		expectNoDifference(rest.chromeOpacity, 1)
		expectNoDifference(rest.shadowOpacity, 1)
		expectNoDifference(rest.cardScale, 1)
		expectNoDifference(rest.cardOpacity, 1)

		// Halfway to the tab's page: the buttons are gone, the shadow half.
		let halfway = appearance(1.15)
		#expect(abs(halfway.pageWindow.minX - 60) < 0.001 && abs(halfway.pageWindow.width - 900) < 0.001, "\(halfway)")
		#expect(halfway.pageWindow.minY == 10 && halfway.pageWindow.height == 600, "\(halfway)")
		#expect(abs(halfway.chromeOpacity) < 0.001)
		#expect(abs(halfway.shadowOpacity - 0.5) < 0.001)

		// At the tab's page and past it, exactly the tab's frame and the page card's corners.
		for scale in [Metrics.fullExpansionScale, 1.6] {
			let full = appearance(scale)
			expectNoDifference(full.pageWindow, expanded)
			expectNoDifference(full.cornerRadius, BrowserMetrics.PageCard.cornerRadius)
			expectNoDifference(full.shadowOpacity, 0)
		}

		// Together: the card keeps its frame and scales, down to the smallest it follows.
		expectNoDifference(appearance(0.9).pageWindow, card)
		expectNoDifference(appearance(0.9).cardScale, 0.9)
		expectNoDifference(appearance(0.1).cardScale, Metrics.minimumScale)

		// Reduce Motion keeps the card its size and still fades it.
		let still = BrowserPeekPinch.appearance(cardPage: card, expandedPage: expanded, scale: 1.2, reduceMotion: true)
		expectNoDifference(still.pageWindow, card)
		let fading = BrowserPeekPinch.appearance(cardPage: card, expandedPage: expanded, scale: 0.85, reduceMotion: true)
		expectNoDifference(fading.cardScale, 1)
		#expect(fading.cardOpacity < 1)

		expectNoDifference(BrowserPeekPinch.opacity(scale: 1.2), 1)
		expectNoDifference(BrowserPeekPinch.opacity(scale: 1), 1)
		#expect(abs(BrowserPeekPinch.opacity(scale: 0.9) - 0.675) < 0.0001)
		expectNoDifference(BrowserPeekPinch.opacity(scale: Metrics.dismissThreshold), Metrics.fadedOpacity)
		expectNoDifference(BrowserPeekPinch.opacity(scale: 0.5), Metrics.fadedOpacity)
	}

	/// The page behind comes back to itself with the fingers as they close, its blur clearing
	/// faster near the end, reached a little past where letting go closes the Peek; apart, it
	/// stays back.
	@Test
	internal func thePageBehindComesBackWithTheFingers() async throws {
		let open = BrowserPeekPinch.underlay(scale: 1)
		expectNoDifference(open.recede, 1)
		expectNoDifference(open.scale, BrowserMetrics.Peek.backgroundScale)
		expectNoDifference(open.blurFraction, 1)
		expectNoDifference(open.opacity, BrowserMetrics.Peek.backgroundOpacity)
		expectNoDifference(BrowserPeekPinch.underlay(scale: 1.3), open)

		let atThreshold = BrowserPeekPinch.underlay(scale: Metrics.dismissThreshold)
		#expect(atThreshold.recede > 0 && atThreshold.recede < 0.5, "\(atThreshold)")
		#expect(atThreshold.blurFraction < atThreshold.recede, "the blur clears ahead of the scale")

		let restored = BrowserPeekPinch.underlay(scale: Metrics.restoredScale)
		expectNoDifference(restored, .init(recede: 0, scale: 1, blurFraction: 0, opacity: 1))
		expectNoDifference(BrowserPeekPinch.underlay(scale: 0.5), restored)

		// Every step together takes it further, never back.
		let steps: [BrowserPeekPinch.Underlay] = stride(from: 1, through: 0.6, by: -0.02).map { BrowserPeekPinch.underlay(scale: $0) }
		#expect(zip(steps, steps.dropFirst()).allSatisfy { $1.recede <= $0.recede && $1.scale >= $0.scale })

		// Reduce Motion: no scale, the blur and the dimming still follow.
		let still = BrowserPeekPinch.underlay(scale: 0.8, reduceMotion: true)
		expectNoDifference(still.scale, 1)
		expectNoDifference(still.recede, atThreshold.recede)
	}

	/// The spring is critically damped: it never passes its target, so the card never overshoots
	/// the tab's size or comes back past its place, and it starts at the fingers' speed.
	@Test
	internal func theSettlingSpringNeverOvershootsAndKeepsTheFingersSpeed() async throws {
		for (start, target, velocity) in [(1.2, 1.3, 2.0), (1.1, 1.0, -0.5), (0.85, 1.0, 0.0), (1.05, 1.3, 6.0)] as [(CGFloat, CGFloat, CGFloat)] {
			let first = BrowserPeekPinchSpring.step(from: start, to: target, velocity: velocity, elapsed: 0)
			expectNoDifference(first.value, start)
			#expect(first.velocity * velocity >= 0 && abs(first.velocity) <= abs(velocity), "\(first.velocity)")
			if abs(velocity) < 2 { expectNoDifference(first.velocity, velocity) }

			var previous = start
			var landedAt: Double?
			for frame in 1...120 {
				let step = BrowserPeekPinchSpring.step(from: start, to: target, velocity: velocity, elapsed: Double(frame) / 120)
				if target > start {
					#expect(step.value <= target + 0.000_1, "\(start)→\(target) at frame \(frame): \(step.value)")
					#expect(step.value >= previous - 0.000_1, "it never turns back")
				} else {
					#expect(step.value >= target - 0.000_1, "\(start)→\(target) at frame \(frame): \(step.value)")
				}
				previous = step.value
				if landedAt == nil, BrowserPeekPinchSpring.hasLanded(step.value, on: target, velocity: step.velocity) {
					landedAt = Double(frame) / 120
				}
			}
			let landed = try #require(landedAt, "\(start)→\(target) lands within a second")
			#expect(landed < 0.6, "\(start)→\(target) landed at \(landed)s")
		}
	}

	/// The page's size at each moment of a pinch (Max, 29 Nov 2026): apart, it grows with the
	/// fingers from the card's page to the tab's, laid out at each size, and reaches the tab's
	/// exactly; together, it keeps the card's size, and the card only scales.
	@Test
	internal func thePagesSizeFollowsTheFingersApartAndStaysTheCardsTogether() async throws {
		let card = CGRect(x: 100, y: 10, width: 800, height: 600)
		let expanded = CGRect(x: 20, y: 0, width: 1000, height: 640)
		func page(_ scale: CGFloat) -> CGRect {
			BrowserPeekPinch.appearance(cardPage: card, expandedPage: expanded, scale: scale).pageWindow
		}

		// Apart: a quarter, half and all of the way.
		for (scale, progress) in [(1.075, 0.25), (1.15, 0.5), (Metrics.fullExpansionScale, 1)] as [(CGFloat, CGFloat)] {
			let size = page(scale)
			#expect(abs(size.width - (800 + 200 * progress)) < 0.001, "\(scale): \(size)")
			#expect(abs(size.height - (600 + 40 * progress)) < 0.001, "\(scale): \(size)")
			#expect(abs(size.minX - (100 - 80 * progress)) < 0.001, "\(scale): \(size)")
		}
		expectNoDifference(page(Metrics.maximumScale), expanded)

		// The card's frame is that page with its buttons beside it.
		let frame = BrowserPeekPinch.cardFrame(page: page(1.15))
		expectNoDifference(frame.width, page(1.15).width + BrowserPeekPinch.controlsWidth)
		expectNoDifference(frame.height, page(1.15).height)

		// Together: the card's own size at every scale; only the card's scale changes.
		for scale in [0.95, 0.8, 0.7, 0.5] as [CGFloat] {
			expectNoDifference(page(scale), card)
			expectNoDifference(BrowserPeekPinch.appearance(cardPage: card, expandedPage: expanded, scale: scale).cardScale, max(scale, Metrics.minimumScale))
		}

		// Under Reduce Motion it never changes size.
		expectNoDifference(BrowserPeekPinch.appearance(cardPage: card, expandedPage: expanded, scale: 1.2, reduceMotion: true).pageWindow, card)
	}

	/// The motion behind the card: the fingers move it, the spring settles it from where they
	/// left it, and a spring the fingers catch stops where it is, so reversing never jumps.
	@Test
	internal func theMotionFollowsTheFingersAndACatchStartsWhereTheCardIs() async throws {
		let motion = BrowserPeekPinchMotion()
		let peek = UUID(1)
		var steps: [CGFloat] = []
		motion.didStep = { steps.append($0) }

		// Let go: the spring takes it back, a frame at a time.
		motion.track(1.2, owner: peek)
		motion.settleByHand(to: 1, velocity: -0.5)
		motion.stepSettle(at: 0)
		motion.stepSettle(at: 0.05)
		let caught = motion.untrackedScale
		#expect(caught > 1 && caught < 1.2, "\(caught)")

		// Caught mid-way: the pinch starts from where the card is.
		var pinch = BrowserPeekPinch()
		pinch.began(allowsExpand: true, allowsDismiss: true, from: caught, at: 1)
		expectNoDifference(pinch.phase, .tracking)
		expectNoDifference(pinch.changed(magnification: 0.01, at: 1.01), true)
		#expect(abs(pinch.scale - caught * 1.01) < 0.000_1)
		motion.track(pinch.scale, owner: peek)
		#expect(!motion.isSettling)

		// A catch is the Peek's even inward with the dismiss flag off, so the page never zooms
		// under a moving card; it stops at the card's own size.
		var inward = BrowserPeekPinch()
		inward.began(allowsExpand: true, allowsDismiss: false, from: caught, at: 2)
		expectNoDifference(inward.changed(magnification: -0.5, at: 2.1), true)
		expectNoDifference(inward.scale, 1)

		motion.settleByHand(to: 1)
		for frame in 1...240 { motion.stepSettle(at: 3 + Double(frame) / 120) }
		expectNoDifference(motion.untrackedScale, 1)
		#expect(!motion.isSettling)
		expectNoDifference(steps.last, 1)

		// Without a display, a settle lands at once.
		var landed = false
		motion.track(1.1, owner: peek)
		motion.settle(to: Metrics.fullExpansionScale) { landed = true }
		#expect(landed)
		expectNoDifference(motion.untrackedScale, Metrics.fullExpansionScale)

		// Another Peek's reset leaves this one's pinch alone.
		motion.reset(owner: UUID(2))
		expectNoDifference(motion.untrackedScale, Metrics.fullExpansionScale)
		motion.reset(owner: peek)
		expectNoDifference(motion.untrackedScale, 1)
	}

	/// Fingers that touch down on a settling card catch it there, at once: the spring doesn't
	/// carry it on under resting fingers, so their first movement doesn't jump it back (Codex,
	/// 29 Nov 2026).
	@Test
	internal func touchingDownOnASettlingCardStopsItWhereItIs() async throws {
		let peek = UUID(7)
		let motion = BrowserPeekPinchMotion()
		motion.track(1.2, owner: peek)
		motion.settleByHand(to: 1, velocity: -0.5)
		motion.stepSettle(at: 0)
		motion.stepSettle(at: 0.05)
		let caught = motion.untrackedScale

		let tracker = BrowserPeekPinchTracker.TrackerView(frame: .init(x: 0, y: 0, width: 400, height: 300))
		tracker.peekID = peek
		tracker.motion = motion
		tracker.allows = { (true, true) }
		let inside = NSPoint(x: 200, y: 150)
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: inside, timestamp: 1))
		#expect(!motion.isSettling)

		// Resting fingers: frames pass, the card stays.
		motion.stepSettle(at: 0.2)
		motion.stepSettle(at: 0.4)
		expectNoDifference(motion.untrackedScale, caught)

		// The first movement starts from where the card is.
		#expect(tracker.handle(phase: .changed, magnification: 0.01, locationInWindow: inside, timestamp: 1.5))
		#expect(abs(motion.untrackedScale - caught * 1.01) < 0.000_1, "\(motion.untrackedScale) from \(caught)")

		// A pinch the Peek doesn't take leaves another Peek's spring alone.
		motion.settleByHand(to: 1)
		tracker.peekID = UUID(8)
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: inside, timestamp: 2))
		#expect(motion.isSettling)
	}

	/// The card grows to the page the tab will have, under the header the pane will draw over
	/// that page, which may not be the header over the page shown now (Codex, 29 Nov 2026): a
	/// site's Peek over a local page loses the developer header, a local page's Peek over a site
	/// gains it, and a split pane keeps its row.
	@Test
	internal func theCardGrowsToThePageUnderTheHeaderTheTabWillHave() async throws {
		let pane = CGRect(x: 240, y: 8, width: 1000, height: 700)
		let local = URL(string: "http://localhost:3000/")
		let site = URL(string: "https://example.com/")
		func page(
			developer: Bool,
			split: Bool,
			_ url: URL?
		) -> CGRect {
			BrowserPeekPaneAnchors(headers: .init(showsDeveloperHeaders: developer, isSplit: split))
				.page(inPane: pane, showing: url)
		}
		let developer = BrowserMetrics.PaneHeader.developerHeight
		let row = BrowserMetrics.PaneHeader.height

		expectNoDifference(page(developer: true, split: false, site), pane)
		expectNoDifference(page(developer: true, split: false, local).minY, pane.minY + developer)
		expectNoDifference(page(developer: true, split: false, local).height, pane.height - developer)
		expectNoDifference(page(developer: true, split: true, site).minY, pane.minY + row)
		expectNoDifference(page(developer: true, split: true, local).minY, pane.minY + developer)
		expectNoDifference(page(developer: false, split: false, local), pane)
		expectNoDifference(page(developer: false, split: true, local).minY, pane.minY + row)

		// A pane that reported no headers is all page.
		expectNoDifference(BrowserPeekPaneAnchors().page(inPane: pane, showing: local), pane)
	}

	@Test
	internal func thePageFillsThePaneWhenTheCardIsExpanded() async throws {
		let pane = CGRect(x: 240, y: 6, width: 1000, height: 700)
		let expanded = BrowserMetrics.Peek.expandedFrame(inPane: pane)
		let controls = BrowserMetrics.Peek.Control.size + BrowserMetrics.Peek.controlsSpacing
		expectNoDifference(expanded.minX, pane.minX)
		expectNoDifference(expanded.width - controls, pane.width)
		expectNoDifference(expanded.height, pane.height)
	}

	// MARK: - Events

	/// The tracker behind the card: the page hears every pinch begin and end, and the movements
	/// of a pinch the Peek has stop at the card.
	@Test
	internal func theTrackerTakesAPinchOverTheCardAndLeavesOthersToThePage() async throws {
		var scales: [CGFloat] = []
		var outcomes: [BrowserPeekPinch.Outcome] = []
		var allowed: (expand: Bool, dismiss: Bool) = (true, true)
		var isEnabled: Bool = true
		let motion = BrowserPeekPinchMotion()
		motion.didStep = { scales.append($0) }
		let tracker = BrowserPeekPinchTracker.TrackerView(frame: .init(x: 100, y: 100, width: 400, height: 300))
		func update() {
			tracker.motion = motion
			tracker.isEnabled = isEnabled
			tracker.allows = { allowed }
			tracker.ended = { outcome, _ in
				outcomes.append(outcome)
				motion.reset()
			}
		}
		update()
		let inside = NSPoint(x: 300, y: 250)
		let outside = NSPoint(x: 40, y: 40)

		// Over the card: begin and end pass, the movement is the Peek's.
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: inside, timestamp: 0))
		#expect(tracker.handle(phase: .changed, magnification: 0.2, locationInWindow: inside, timestamp: 0.3))
		#expect(!tracker.handle(phase: .ended, magnification: 0, locationInWindow: inside, timestamp: 0.4))
		expectNoDifference(scales, [1.2, 1])
		expectNoDifference(outcomes, [.expand])

		// Begun beside the card: all the page's.
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: outside, timestamp: 1))
		#expect(!tracker.handle(phase: .changed, magnification: 0.2, locationInWindow: outside, timestamp: 1.3))
		#expect(!tracker.handle(phase: .ended, magnification: 0, locationInWindow: outside, timestamp: 1.4))
		expectNoDifference(outcomes, [.expand])

		// A direction that's off: all the page's.
		allowed = (false, true)
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: inside, timestamp: 2))
		#expect(!tracker.handle(phase: .changed, magnification: 0.2, locationInWindow: inside, timestamp: 2.3))
		#expect(!tracker.handle(phase: .ended, magnification: 0, locationInWindow: inside, timestamp: 2.4))
		expectNoDifference(scales, [1.2, 1])
		expectNoDifference(outcomes, [.expand])

		// A Peek that's closing takes none.
		allowed = (true, true)
		isEnabled = false
		update()
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: inside, timestamp: 3))
		#expect(!tracker.handle(phase: .changed, magnification: -0.4, locationInWindow: inside, timestamp: 3.3))
		#expect(!tracker.handle(phase: .ended, magnification: 0, locationInWindow: inside, timestamp: 3.4))
		expectNoDifference(outcomes, [.expand])
	}

	// MARK: - The page's own zoom

	/// ⌘+ and ⌘− zoom the page in a Peek whatever the pinch does: they're commands, routed to
	/// the Peek's page.
	@Test
	internal func zoomCommandsStillReachThePeeksPage() async throws {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		let state = AppFeature.State(main: main)
		var commands: [BrowserEngineClient.Command] = []
		var zoomed: Set<BrowserCore.Tab.ID> = []
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
			$0.browserEngine.command = { id, command in
				guard case .zoom = command else { return }
				commands.append(command)
				zoomed.insert(id)
			}
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://preview.example/")!,
			sourceWindowID: state.main.id,
			sourcePaneID: state.main.viewer.activePaneID
		))))
		await store.finish()
		let peek = try #require(store.state.peeks.first)

		let target = store.state.commandTarget(in: state.main.id)
		expectNoDifference(target, .peek(peek.id))
		await store.send(.ui(.command(.zoomIn, target)))
		await store.send(.ui(.command(.zoomOut, target)))
		await store.finish()
		expectNoDifference(commands, [.zoom(.zoomIn), .zoom(.zoomOut)])
		expectNoDifference(zoomed, [peek.tab.id])
	}

	private static func pinch(
		expand: Bool,
		dismiss: Bool
	) -> BrowserPeekPinch {
		var pinch = BrowserPeekPinch()
		pinch.began(allowsExpand: expand, allowsDismiss: dismiss, at: 0)
		return pinch
	}
}
