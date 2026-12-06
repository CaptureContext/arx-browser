import BrowserCore
import BrowserEngineClient
import BrowserSurfaceClient
import CustomDump
import Foundation
import MainFeature
import PeekFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// A pinch apart opens a Peek as a tab where it is (29 Nov 2026): the card grows to the tab's
/// page and stays, the tab is made meanwhile, and only once both are there does the pane take
/// the page, which never leaves the window; the card goes once the pane has it.
@MainActor
@Suite(.dependencies)
internal struct PeekHandOverTests {
	@Test(arguments: [false, true])
	internal func thePaneTakesThePageOnceTheCardHasGrownAndTheTabIsReady(cardLandsFirst: Bool) async throws {
		let state = Self.fixture()
		let paneID = state.main.viewer.activePaneID
		let released = LockIsolated<[BrowserCore.Tab.ID]>([])
		let clock = TestClock()
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(
				attach: { _, _ in },
				detach: { _ in },
				release: { id in released.withValue { $0.append(id) } }
			)
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in Issue.record("A Peek opened as a tab keeps its page") }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://preview.example/")!,
			sourceWindowID: state.main.id,
			sourcePaneID: paneID
		))))
		await store.finish()
		let peek = try #require(store.state.peeks.first)
		released.setValue([])

		if cardLandsFirst {
			await store.send(.peeks(.element(id: peek.id, action: .ui(.expand))))
			await store.send(.peeks(.element(id: peek.id, action: .ui(.expanded))))
			await store.receive(\.peekPresentation.event.peekPromotionReady)
		} else {
			// The tab is ready first and waits for the card.
			await store.send(.peeks(.element(id: peek.id, action: .ui(.expand))))
			await store.receive(\.peekPresentation.event.peekPromotionReady)
			expectNoDifference(store.state.peeks[id: peek.id]?.isPromotionReady, true)
			expectNoDifference(store.state.peeks[id: peek.id]?.phase, .promoting)
			expectNoDifference(store.state.peekTransitions[peek.id], nil)
			await store.send(.peeks(.element(id: peek.id, action: .ui(.expanded))))
			await store.receive(\.peekPresentation.event.peekPromotionReady)
		}
		await store.receive(\.peekPresentation.event.peekReleased)
		await store.receive { if case .main(.viewer(.item(.show))) = $0 { true } else { false } }

		// The pane shows the tab while the card, holding nothing of its own, is still over it.
		let yielding = try #require(store.state.peeks[id: peek.id])
		#expect(yielding.isYielding)
		expectNoDifference(store.state.main.viewer.activePaneID, paneID)
		expectNoDifference(store.state.main.viewer.item.tab?.id, peek.tab.id)
		expectNoDifference(store.state.workspace.tabs.last?.id, peek.tab.id)

		// The page never left the window.
		expectNoDifference(released.value, [])

		// The window's commands are the tab's again, not the leaving card's.
		expectNoDifference(store.state.commandTarget(in: state.main.id), .window(state.main.id, paneID: paneID))
		expectNoDifference(store.state.frontPeek(in: state.main.id), nil)

		// The pane has the page: the card goes.
		await store.send(.peeks(.element(id: peek.id, action: .ui(.pageHandedOver))))
		await store.receive(\.peekPresentation.finishHandOver)
		#expect(store.state.peeks.isEmpty)
		await clock.run(timeout: .seconds(10))

		// The pane's own effects take a while when many tests run at once.
		await store.finish(timeout: .seconds(10))
	}

	/// A page that never reaches the pane, as one that closed meanwhile, doesn't keep the card up.
	@Test
	internal func theCardGoesAfterAMomentIfThePageNeverMoves() async throws {
		let state = Self.fixture()
		let clock = TestClock()
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(attach: { _, _ in }, detach: { _ in })
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://preview.example/")!,
			sourceWindowID: state.main.id,
			sourcePaneID: state.main.viewer.activePaneID
		))))
		await store.finish()
		let peek = try #require(store.state.peeks.first)
		await store.send(.peeks(.element(id: peek.id, action: .ui(.expand))))
		await store.send(.peeks(.element(id: peek.id, action: .ui(.expanded))))
		await store.receive(\.peekPresentation.event.peekReleased)
		#expect(store.state.peeks[id: peek.id]?.isYielding == true)

		await clock.advance(by: .milliseconds(499))
		#expect(store.state.peeks[id: peek.id] != nil)
		await clock.advance(by: .milliseconds(1))
		await store.receive(\.peekPresentation.finishHandOver)
		#expect(store.state.peeks.isEmpty)
	}

	/// The button, and a pinch over Little Arx, still open it as before: the page leaves the card
	/// and the card goes at once.
	@Test
	internal func theButtonStillReleasesThePageAndTheCardGoesAtOnce() async throws {
		let state = Self.fixture()
		let released = LockIsolated<[BrowserCore.Tab.ID]>([])
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(
				attach: { _, _ in },
				detach: { _ in },
				release: { id in released.withValue { $0.append(id) } }
			)
			$0.uuid = .incrementing
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { _ in }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.peekPresentation(.ui(.peekURL(
			URL(string: "https://preview.example/")!,
			sourceWindowID: state.main.id,
			sourcePaneID: state.main.viewer.activePaneID
		))))
		await store.finish()
		let peek = try #require(store.state.peeks.first)
		released.setValue([])
		await store.send(.peeks(.element(id: peek.id, action: .ui(.promote(.tab)))))
		await store.receive(\.peekPresentation.event.peekReleased)
		await store.finish()
		#expect(store.state.peeks.isEmpty)
		expectNoDifference(released.value, [peek.tab.id])
	}

	/// A promotion that fails leaves the Peek as it was, ready for the next pinch.
	@Test
	internal func aFailedHandOverLeavesThePeekAsItWas() async throws {
		var state = PeekFeature.State(
			id: UUID(1),
			source: .init(
				windowID: UUID(2),
				paneID: UUID(3),
				tabID: nil,
				spaceID: .init(rawValue: UUID(4)),
				profileID: .init(rawValue: UUID(5)),
				identity: "Default"
			),
			tab: .init(id: .init(rawValue: UUID(6)), profileID: .init(rawValue: UUID(5)), restoration: .init(title: "", url: URL(string: "https://a.example")!)),
			isTemporary: true
		)
		state.phase = .idle
		let store = TestStore(initialState: state) { PeekFeature() }
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.ui(.expand)) {
			$0.handsOver = true
			$0.phase = .promoting
		}
		await store.send(.ui(.expanded)) { $0.isExpanded = true }
		await store.send(.event(.promotionFailed("No"))) {
			$0.phase = .idle
			$0.error = "No"
			$0.handsOver = false
			$0.isExpanded = false
		}

		// A Little Arx window's Peek becomes a tab elsewhere: it can't hand its page over in place.
		var little = state
		little.source = .init(
			windowID: UUID(2),
			paneID: UUID(2),
			tabID: nil,
			spaceID: .init(rawValue: UUID(4)),
			profileID: .init(rawValue: UUID(5)),
			identity: "Default",
			host: .littleArx(generation: 0)
		)
		let littleStore = TestStore(initialState: little) { PeekFeature() }
		littleStore.exhaustivity = .off(showSkippedAssertions: false)
		await littleStore.send(.ui(.expand)) {
			$0.handsOver = false
			$0.phase = .promoting
		}
	}

	private static func fixture() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		return .init(main: main)
	}
}
