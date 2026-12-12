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

/// DEV-1509: a closed Peek's card goes first, its page still in it, and only then is its tab freed:
/// the page leaves the card, and the engine closes it. Whatever cuts the card's close short (its
/// window closing, another Peek opening, its tab going out of sight) frees the tab at once.
@MainActor
@Suite(.dependencies)
internal struct PeekDismissalTests {
	/// The order the tab is freed in, as the engine and the window's hosts hear it.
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

	@Test
	internal func theCardClosesBeforeItsTabIsFreed() async throws {
		let fixture = try await Self.openPeek(clicked: true)
		let store = fixture.store
		let peek = fixture.peek

		await store.send(.peeks(.element(id: peek.id, action: .ui(.close))))
		await store.receive(\.peeks)
		await store.receive(\.peeks)

		// The card is closing over its page: nothing is freed yet, and the page is still the card's.
		let closing = try #require(store.state.peeks[id: peek.id])
		expectNoDifference(closing.phase, .dismissing)
		#expect(closing.isDismissed)
		expectNoDifference(closing.viewer.tab?.id, peek.tab.id)
		expectNoDifference(store.state.peekTransitions[peek.id] == nil, true)
		expectNoDifference(fixture.freed.value, [])

		// Not before the card has gone.
		await fixture.clock.advance(by: BrowserPeekMotion.dismissalHold - .milliseconds(1))
		expectNoDifference(fixture.freed.value, [])
		expectNoDifference(store.state.peeks[id: peek.id]?.phase, .dismissing)

		await fixture.clock.advance(by: .milliseconds(1))
		await store.receive(\.peekPresentation.finishDismissal)
		expectNoDifference(store.state.peeks[id: peek.id]?.phase, .releasing)
		await store.receive(\.peekPresentation.event.peekReleased)
		expectNoDifference(fixture.freed.value, [.surface(peek.tab.id), .engine(peek.tab.id)])
		#expect(store.state.peeks.isEmpty)
		await store.finish()
	}

	/// A Peek that appeared at once, from the keyboard, a menu or a typed address, has no card
	/// animation to wait for.
	@Test
	internal func aPeekOpenedWithoutAClickIsFreedAtOnce() async throws {
		let fixture = try await Self.openPeek(clicked: false)
		let store = fixture.store
		let peek = fixture.peek

		await store.send(.peeks(.element(id: peek.id, action: .ui(.close))))
		await store.receive(\.peeks)
		await store.receive(\.peeks)
		expectNoDifference(store.state.peeks[id: peek.id]?.isDismissed, false)
		await store.receive(\.peekPresentation.event.peekReleased)
		expectNoDifference(fixture.freed.value, [.surface(peek.tab.id), .engine(peek.tab.id)])
		#expect(store.state.peeks.isEmpty)
		await store.finish()
	}

	/// DEV-1533: closing the tab a Peek is over closes the card where it is, blurring with its page,
	/// and the window's later actions don't cut it short; its tab is freed once it has gone.
	@Test
	internal func closingItsTabClosesTheCardWithItsBlur() async throws {
		let fixture = try await Self.openPeek(clicked: true)
		let store = fixture.store
		let peek = fixture.peek
		let tabID = try #require(peek.source.tabID)
		// The closed tab's own page closes too; only the Peek's is followed here.
		let peekFreed: () -> [Freed] = {
			fixture.freed.value.filter { $0 == .surface(peek.tab.id) || $0 == .engine(peek.tab.id) }
		}
		guard case .unpinned = store.state.workspace.location(of: tabID) else {
			Issue.record("The fixture's tab is an open tab")
			return
		}

		// The tab row's close button.
		await store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tabID.rawValue)))))))
		await store.skipReceivedActions(strict: false)
		#expect(!store.state.workspace.tabs.ids.contains(tabID))
		let closing = try #require(store.state.peeks[id: peek.id])
		expectNoDifference(closing.phase, .dismissing)
		#expect(closing.isDismissed)
		expectNoDifference(peekFreed(), [])

		// The window goes on, as after any tab closes; the card keeps closing.
		await store.send(.main(.synchronize))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: peek.id]?.phase, .dismissing)
		expectNoDifference(peekFreed(), [])

		await fixture.clock.advance(by: BrowserPeekMotion.dismissalHold)
		await store.receive(\.peekPresentation.finishDismissal)
		await store.receive(\.peekPresentation.event.peekReleased)
		await store.skipReceivedActions(strict: false)
		expectNoDifference(peekFreed(), [.surface(peek.tab.id), .engine(peek.tab.id)])
		#expect(store.state.peeks.isEmpty)
		await store.finish()
	}

	/// Another Peek opened while one closes: the closing one's tab is freed now, and the new one
	/// opens after it, with no wait for the card.
	@Test
	internal func anotherPeekOpeningFreesTheClosingOneAtOnce() async throws {
		let fixture = try await Self.openPeek(clicked: true)
		let store = fixture.store
		let peek = fixture.peek

		await store.send(.peeks(.element(id: peek.id, action: .ui(.close))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: peek.id]?.phase, .dismissing)

		let source = peek.source
		await store.send(.peekPresentation(.ui(.peekURLFromSource(
			URL(string: "https://preview.example/next")!,
			source,
			origin: CGPoint(x: 300, y: 200)
		))))
		await store.receive(\.peekPresentation.finishDismissal)
		await store.receive(\.peekPresentation.event.peekReleased)
		await store.skipReceivedActions(strict: false)
		expectNoDifference(fixture.freed.value.first, .surface(peek.tab.id))
		#expect(fixture.freed.value.contains(.engine(peek.tab.id)))

		let next = try #require(store.state.peeks.first)
		#expect(next.id != peek.id)
		expectNoDifference(next.tab.restoration.url, URL(string: "https://preview.example/next")!)
		expectNoDifference(next.phase, .idle)

		// The first card's timer was dropped: it never frees anything later.
		fixture.freed.setValue([])
		await fixture.clock.advance(by: BrowserPeekMotion.dismissalHold)
		expectNoDifference(fixture.freed.value, [])
		await store.finish()
	}

	/// The window closing while its Peek's card closes: the tab is freed now, and the window closes
	/// after it, as it does after any Peek over it.
	@Test
	internal func theWindowClosingFreesTheClosingPeekAtOnce() async throws {
		let fixture = try await Self.openPeek(clicked: true, inAdditionalWindow: true)
		let store = fixture.store
		let peek = fixture.peek
		let windowID = peek.source.windowID

		await store.send(.peeks(.element(id: peek.id, action: .ui(.close))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: peek.id]?.phase, .dismissing)

		await store.send(.ui(.closeAdditionalWindow(windowID)))
		await store.receive(\.peekPresentation.finishDismissal)
		await store.receive(\.peekPresentation.event.peekReleased)
		await store.skipReceivedActions(strict: false)
		expectNoDifference(fixture.freed.value, [.surface(peek.tab.id), .engine(peek.tab.id)])
		#expect(store.state.peeks.isEmpty)
		expectNoDifference(store.state.windows[id: windowID] == nil, true)
		await store.finish()
	}

	/// A window closed with a Peek open closes the Peek and frees its tab at once: the window is
	/// going, and its card with it.
	@Test
	internal func aWindowClosedWithAPeekOpenDoesNotWaitForTheCard() async throws {
		let fixture = try await Self.openPeek(clicked: true, inAdditionalWindow: true)
		let store = fixture.store
		let peek = fixture.peek
		let windowID = peek.source.windowID

		await store.send(.ui(.closeAdditionalWindow(windowID)))
		await store.skipReceivedActions(strict: false)
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(fixture.freed.value, [.surface(peek.tab.id), .engine(peek.tab.id)])
		#expect(store.state.peeks.isEmpty)
		expectNoDifference(store.state.windows[id: windowID] == nil, true)
	}

	/// Its tab going out of sight, as another space is selected, while the card closes: it isn't
	/// parked with its space, and its tab is freed now.
	@Test
	internal func aSpaceChangeFreesTheClosingPeekAtOnce() async throws {
		let fixture = try await Self.openPeek(clicked: true)
		let store = fixture.store
		let peek = fixture.peek

		await store.send(.peeks(.element(id: peek.id, action: .ui(.close))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.peeks[id: peek.id]?.phase, .dismissing)

		let other = try #require(store.state.workspace.spaces.first { $0.id != peek.source.spaceID && $0.profileID == peek.source.profileID })
		await store.send(.main(.sidebar(.ui(.spaceSelected(other.id)))))
		await store.receive(\.peekPresentation.finishDismissal)
		await store.receive(\.peekPresentation.event.peekReleased)
		await store.skipReceivedActions(strict: false)
		expectNoDifference(fixture.freed.value, [.surface(peek.tab.id), .engine(peek.tab.id)])
		#expect(store.state.peeks.isEmpty)
		await store.finish()
	}

	// MARK: - Fixture

	private static func openPeek(
		clicked: Bool,
		inAdditionalWindow: Bool = false
	) async throws -> Fixture {
		let organization = IntegrationFeatureTests().fixture()
		var main = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id)
		main.viewer.item.tab = organization.tabs[0]
		var state = AppFeature.State(main: main)
		var windowID = state.main.id
		if inAdditionalWindow {
			windowID = UUID(77)
			var additional = MainFeature.State(organization: organization, spaceID: organization.spaces[0].id, id: windowID)
			additional.viewer.item.tab = organization.tabs[0]
			state.main.viewer.item.tab = nil
			state.windows.append(additional)
		}
		let paneID = try #require(state.window(windowID)?.viewer.activePaneID)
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
		let url = URL(string: "https://preview.example/")!
		await store.send(.peekPresentation(.ui(.peekURLFromSource(url, source, origin: clicked ? CGPoint(x: 420, y: 310) : nil))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let peek = try #require(store.state.peeks.first)
		expectNoDifference(peek.phase, .idle)
		freed.setValue([])
		return .init(store: store, clock: clock, freed: freed, peek: peek)
	}
}
