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

	@Test
	internal func theGestureFlagsAreOffUntilTurnedOn() async throws {
		let defaults = try #require(UserDefaults(suiteName: "PeekPinchTests.\(UUID())"))
		var allowed = PeekPinchFlags.allowed(environment: [:], defaults: defaults)
		#expect(!allowed.expand && !allowed.dismiss)

		FeatureFlag.peekPinchExpand.set(true, defaults: defaults)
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

	@Test
	internal func theCardGrowsToThePaneAndShrinksAboutItsCentre() async throws {
		let card = CGRect(x: 100, y: 10, width: 800, height: 600)
		let expanded = CGRect(x: 20, y: 10, width: 1000, height: 600)
		expectNoDifference(BrowserPeekPinch.frame(card: card, expanded: expanded, scale: 1), card)

		// Halfway to where the card has reached the pane.
		let halfway = BrowserPeekPinch.frame(card: card, expanded: expanded, scale: 1.15)
		#expect(abs(halfway.minX - 60) < 0.001 && abs(halfway.width - 900) < 0.001, "\(halfway)")
		#expect(halfway.minY == 10 && halfway.height == 600, "\(halfway)")
		expectNoDifference(BrowserPeekPinch.frame(card: card, expanded: expanded, scale: Metrics.fullExpansionScale), expanded)
		expectNoDifference(BrowserPeekPinch.frame(card: card, expanded: expanded, scale: 1.6), expanded)
		expectNoDifference(
			BrowserPeekPinch.frame(card: card, expanded: expanded, scale: 0.5),
			CGRect(x: 300, y: 160, width: 400, height: 300)
		)
		expectNoDifference(
			BrowserPeekPinch.frame(card: card, expanded: expanded, scale: 0.1),
			CGRect(x: 300, y: 160, width: 400, height: 300)
		)

		expectNoDifference(BrowserPeekPinch.opacity(scale: 1.2), 1)
		expectNoDifference(BrowserPeekPinch.opacity(scale: 1), 1)
		#expect(abs(BrowserPeekPinch.opacity(scale: 0.9) - 0.675) < 0.0001)
		expectNoDifference(BrowserPeekPinch.opacity(scale: Metrics.dismissThreshold), Metrics.fadedOpacity)
		expectNoDifference(BrowserPeekPinch.opacity(scale: 0.5), Metrics.fadedOpacity)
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
		let tracker = BrowserPeekPinchTracker.TrackerView(frame: .init(x: 100, y: 100, width: 400, height: 300))
		func update() {
			tracker.isEnabled = isEnabled
			tracker.allows = { allowed }
			tracker.changed = { scales.append($0) }
			tracker.ended = { outcomes.append($0) }
		}
		update()
		let inside = NSPoint(x: 300, y: 250)
		let outside = NSPoint(x: 40, y: 40)

		// Over the card: begin and end pass, the movement is the Peek's.
		#expect(!tracker.handle(phase: .began, magnification: 0, locationInWindow: inside, timestamp: 0))
		#expect(tracker.handle(phase: .changed, magnification: 0.2, locationInWindow: inside, timestamp: 0.3))
		#expect(!tracker.handle(phase: .ended, magnification: 0, locationInWindow: inside, timestamp: 0.4))
		expectNoDifference(scales, [1.2])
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
		expectNoDifference(scales, [1.2])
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
