import AppUI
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

/// DEV-1534: a link opened as a Peek from a Peek's page opens a Peek over it, page → Peek → Peek
/// → Peek, while the pane has room. Only the top one is in front: Escape and a click outside
/// close it alone, promoting promotes it alone, and closing the page's tab closes them all.
@MainActor
@Suite(.dependencies)
internal struct PeekNestingTests {
	@Test
	internal func threeLevelsOpenAndAFourthIsLeftToThePage() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store

		let second = try await Self.openOver(fixture.peek, path: "second", store: store)
		let third = try await Self.openOver(second, path: "third", store: store)
		expectNoDifference(store.state.peeks.map(\.depth), [1, 2, 3])
		expectNoDifference(store.state.peeks.map(\.parentID), [nil, fixture.peek.id, second.id])
		expectNoDifference(Set(store.state.peeks.map(\.stackID)), [fixture.peek.id])
		expectNoDifference(store.state.peeks.map(\.isCovered), [true, true, false])
		expectNoDifference(store.state.frontPeek(in: fixture.peek.source.windowID)?.id, third.id)

		// Every level is over the same tab, so it's parked and comes back with it.
		#expect(store.state.peeks.allSatisfy { $0.source == fixture.peek.source })

		// The fourth: the page in the top Peek follows the link itself, as before.
		let placement = try #require(Self.placement(of: third, in: store.state))
		#expect(store.state.linkOpenAction(Self.url("fourth"), route: .peek, placement: placement, origin: nil) == nil)
		await store.send(.peekPresentation(.ui(.peekURLOverPeek(Self.url("fourth"), peekID: third.id, origin: nil))))
		await store.finish()
		expectNoDifference(store.state.peeks.count, 3)
	}

	/// A pane with room for one Peek leaves a link in it to its page.
	@Test
	internal func aPaneTooSmallForASecondLevelKeepsOne() async throws {
		let fixture = try await Self.openPeek(room: 1)
		let store = fixture.store
		let placement = try #require(Self.placement(of: fixture.peek, in: store.state))
		#expect(store.state.linkOpenAction(Self.url("second"), route: .peek, placement: placement, origin: nil) == nil)
		#expect(!store.state.canOpenPeek(over: fixture.peek))

		// The window's host measures more room, and the same link opens a Peek over it.
		await store.send(.peekPresentation(.ui(.peekRoomChanged(windowID: fixture.peek.source.windowID, depth: 2))))
		let routed = store.state.linkOpenAction(Self.url("second"), route: .peek, placement: placement, origin: nil)
		guard case .peekPresentation(.ui(.peekURLOverPeek(_, peekID: fixture.peek.id, origin: _)))? = routed else {
			Issue.record("\(String(describing: routed))")
			return
		}
	}

	/// Only the Peek in front opens one over it: a covered Peek's page isn't reached.
	@Test
	internal func onlyTheTopPeekOpensOneOverIt() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		_ = try await Self.openOver(fixture.peek, path: "second", store: store)
		let covered = try #require(store.state.peeks[id: fixture.peek.id])
		#expect(!store.state.canOpenPeek(over: covered))
		await store.send(.peekPresentation(.ui(.peekURLOverPeek(Self.url("other"), peekID: covered.id, origin: nil))))
		await store.finish()
		expectNoDifference(store.state.peeks.count, 2)
	}

	@Test
	internal func escapeAndAClickOutsideUnwindOneLevelAtATime() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		let windowID = fixture.peek.source.windowID
		let second = try await Self.openOver(fixture.peek, path: "second", store: store)
		let third = try await Self.openOver(second, path: "third", store: store)

		// Escape in the top page closes the top Peek.
		await store.send(.peeks(.element(id: third.id, action: .ui(.close))))
		await Self.settle(store, fixture.clock)
		expectNoDifference(store.state.peeks.map(\.id), [fixture.peek.id, second.id])
		expectNoDifference(store.state.peeks.map(\.isCovered), [true, false])
		expectNoDifference(store.state.frontPeek(in: windowID)?.id, second.id)

		// A click outside closes the next.
		await store.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID))))
		await Self.settle(store, fixture.clock)
		expectNoDifference(store.state.peeks.map(\.id), [fixture.peek.id])
		expectNoDifference(store.state.peeks.map(\.isCovered), [false])

		await store.send(.peekPresentation(.ui(.dismissPeek(windowID: windowID))))
		await Self.settle(store, fixture.clock)
		#expect(store.state.peeks.isEmpty)
	}

	/// The level below comes back as the card over it starts closing, as the page behind does.
	@Test
	internal func theLevelBelowIsUncoveredAsTheCardOverItCloses() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		let second = try await Self.openOver(fixture.peek, path: "second", store: store)
		await store.send(.peeks(.element(id: second.id, action: .ui(.close))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: second.id]?.phase, .dismissing)
		expectNoDifference(store.state.peeks[id: fixture.peek.id]?.isCovered, false)
		await Self.settle(store, fixture.clock)
	}

	@Test
	internal func promotingTheTopPromotesOnlyIt() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		let windowID = fixture.peek.source.windowID
		let second = try await Self.openOver(fixture.peek, path: "second", store: store)

		await store.send(.peekPresentation(.ui(.promotePeek(windowID: windowID, destination: .tab))))
		await Self.settle(store, fixture.clock)
		#expect(store.state.workspace.tabs.contains { $0.id == second.tab.id }, "the top Peek is a tab")
		#expect(!store.state.workspace.tabs.contains { $0.id == fixture.peek.tab.id })
		#expect(store.state.peeks[id: second.id] == nil)
		#expect(store.state.peeks[id: fixture.peek.id] != nil, "the Peek below it stays, with its tab")
	}

	@Test
	internal func closingThePagesTabClosesEveryLevel() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		let second = try await Self.openOver(fixture.peek, path: "second", store: store)
		_ = try await Self.openOver(second, path: "third", store: store)
		let tabID = try #require(fixture.peek.source.tabID)

		guard case .unpinned = store.state.workspace.location(of: tabID) else {
			Issue.record("The fixture's tab is an open tab")
			return
		}
		await store.send(.main(.sidebar(.ui(.sidebar(.closeTabs([.tab(tabID.rawValue)]))))))
		await store.skipReceivedActions(strict: false)
		#expect(!store.state.workspace.tabs.ids.contains(tabID))
		await Self.settle(store, fixture.clock)
		#expect(store.state.peeks.isEmpty)
		let freed = fixture.freed.value
		for peek in [fixture.peek, second] {
			#expect(freed.contains(.engine(peek.tab.id)), "\(peek.tab.restoration.url)")
		}
	}

	/// A Peek over a Peek that has gone goes too.
	@Test
	internal func aPeekWhosePeekBelowHasGoneCloses() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		let second = try await Self.openOver(fixture.peek, path: "second", store: store)
		await store.send(.peeks(.element(id: fixture.peek.id, action: .ui(.close))))
		await Self.settle(store, fixture.clock)
		#expect(store.state.peeks[id: second.id] == nil)
		#expect(store.state.peeks.isEmpty)
	}

	/// A Peek replacing the top one, from the keyboard or an agent, takes its level.
	@Test
	internal func aReplacementKeepsItsLevel() async throws {
		let fixture = try await Self.openPeek(room: 3)
		let store = fixture.store
		let second = try await Self.openOver(fixture.peek, path: "second", store: store)
		await store.send(.peekPresentation(.ui(.peekURLFromSource(Self.url("replacement"), fixture.peek.source))))
		await Self.settle(store, fixture.clock)
		let top = try #require(store.state.frontPeek(in: fixture.peek.source.windowID))
		#expect(top.id != second.id)
		expectNoDifference(top.parentID, fixture.peek.id)
		expectNoDifference(top.depth, 2)
		expectNoDifference(top.tab.restoration.url, Self.url("replacement"))
		expectNoDifference(store.state.peeks.count, 2)
	}

	// MARK: - Fixture

	private enum Freed: Equatable {
		case surface(BrowserCore.Tab.ID)
		case engine(BrowserCore.Tab.ID)
	}

	private struct Fixture {
		let store: TestStoreOf<AppFeature>
		let clock: TestClock<Duration>
		let freed: LockIsolated<[Freed]>
		let peek: PeekFeature.State
	}

	private static func url(_ path: String) -> URL {
		URL(string: "https://preview.example/\(path)")!
	}

	private static func placement(of peek: PeekFeature.State, in state: AppFeature.State) -> LinkContextPlacement? {
		state.nativeContentPlacement(tabID: peek.tab.id, profileID: peek.tab.profileID, isPrivate: false)
	}

	/// Opens a link from `peek`'s page as a Peek, through the link route.
	private static func openOver(
		_ peek: PeekFeature.State,
		path: String,
		store: TestStoreOf<AppFeature>
	) async throws -> PeekFeature.State {
		let placement = try #require(Self.placement(of: peek, in: store.state))
		expectNoDifference(placement.peekID, peek.id)
		let action = try #require(store.state.linkOpenAction(Self.url(path), route: .peek, placement: placement, origin: CGPoint(x: 500, y: 300)))
		await store.send(action)
		await store.finish()
		await store.skipReceivedActions(strict: false)
		return try #require(store.state.peeks.first { $0.tab.restoration.url == Self.url(path) })
	}

	private static func settle(_ store: TestStoreOf<AppFeature>, _ clock: TestClock<Duration>) async {
		await store.skipReceivedActions(strict: false)
		await clock.advance(by: BrowserPeekMotion.dismissalHold)
		await store.finish()
		await store.skipReceivedActions(strict: false)
		await clock.advance(by: BrowserPeekMotion.dismissalHold)
		await store.finish()
		await store.skipReceivedActions(strict: false)
	}

	private static func openPeek(room: Int) async throws -> Fixture {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		var state = AppFeature.State(main: main)
		let windowID = state.main.id
		state.peekRoom[windowID] = room
		let paneID = state.main.viewer.activePaneID
		let source = try #require(state.peekSource(windowID: windowID, paneID: paneID))

		let clock = TestClock()
		let freed = LockIsolated<[Freed]>([])
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.browserSurface = .init(
				attach: { _, _ in },
				detach: { _ in },
				release: { id in freed.withValue { $0.append(.surface(id)) } }
			)
			$0.uuid = .incrementing
			$0.continuousClock = clock
			$0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
			$0.browserEngine.open = { _ in }
			$0.browserEngine.close = { id in freed.withValue { $0.append(.engine(id)) } }
			$0.browserEngine.permitsClosing = { _ in true }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		await store.send(.peekPresentation(.ui(.peekURLFromSource(Self.url("first"), source, origin: CGPoint(x: 420, y: 310)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let peek = try #require(store.state.peeks.first)
		expectNoDifference(peek.phase, .idle)
		freed.setValue([])
		return .init(store: store, clock: clock, freed: freed, peek: peek)
	}
}
