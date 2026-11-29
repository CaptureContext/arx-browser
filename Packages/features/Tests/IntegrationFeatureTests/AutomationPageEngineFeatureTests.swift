import BrowserAutomationClient
import BrowserCore
import ComposableArchitecture
import CustomDump
import Foundation
import Testing

@testable import AppFeature

/// DEV-1373: an agent moves a tab's site to WebKit or back with `setPageEngine`, a browser admin
/// change that waits for the person's approval and then does what the site menu's Open in WebKit
/// does.
@MainActor
@Suite
internal struct AutomationPageEngineFeatureTests {
	private typealias Base = AutomationManagementFeatureTests

	private static func snapshot(_ engine: PageEngine) -> BrowserSessionSnapshot {
		.init(navigation: .init(url: Base.url, engine: engine), revision: 1, documentRevision: 1)
	}

	private static func state(
		capabilities: Set<AutomationCapability> = [.read, .organize, .browserAdmin]
	) -> AppFeature.State {
		var state = Base.state()
		state.automationPreferences.clients[0].approvalPolicy = .alwaysAsk
		state.automationPreferences.clients[0].capabilities = capabilities
		return state
	}

	private static func request(
		_ engine: PageEngine,
		state: AppFeature.State,
		current: PageEngine = .chromium
	) -> AutomationRequest {
		let client = state.automationPreferences.clients[0]
		let items = AutomationInventoryBuilder.items(
			client: client,
			organization: state.workspace,
			snapshots: [Base.firstTab: snapshot(current), Base.secondTab: snapshot(.chromium)]
		)
		let item = items.first { $0.id == Base.firstTab.rawValue }
		return .init(
			id: UUID(84),
			clientID: client.id,
			sessionID: UUID(81),
			operation: .command(.init(
				operationID: UUID(83),
				action: .setPageEngine,
				targetID: Base.firstTab.rawValue,
				expectedRevision: item?.revision ?? String(repeating: "0", count: 64),
				engine: engine
			))
		)
	}

	private final class Moves: @unchecked Sendable {
		let value = LockIsolated<[(BrowserCore.Tab.ID, PageEngine)]>([])
	}

	private static func store(
		_ state: AppFeature.State,
		current: PageEngine = .chromium,
		moves: Moves
	) -> (TestStoreOf<AppFeature>, LockIsolated<[AutomationResult]>) {
		Base.store(state) {
			$0.browserEngine.snapshot = { id in
				id == Base.firstTab ? snapshot(current) : snapshot(.chromium)
			}
			$0.pageEngines.engine = { _ in current }
			$0.pageEngines.move = { id, engine, _ in
				moves.value.withValue { $0.append((id, engine)) }
				return true
			}
		}
	}

	@Test
	internal func theInventoryNamesEachTabsEngine() {
		let state = Self.state()
		let client = state.automationPreferences.clients[0]
		let items = AutomationInventoryBuilder.items(
			client: client,
			organization: state.workspace,
			snapshots: [Base.firstTab: Self.snapshot(.webKit), Base.secondTab: Self.snapshot(.chromium)]
		)
		expectNoDifference(items.first { $0.id == Base.firstTab.rawValue }?.engine, .webKit)
		expectNoDifference(items.first { $0.id == Base.secondTab.rawValue }?.engine, .chromium)
	}

	@Test
	internal func movingASiteToWebKitWaitsForApprovalThenListsItAndMovesTheTab() async throws {
		let state = Self.state()
		let moves = Moves()
		let (store, responses) = Self.store(state, moves: moves)
		let request = Self.request(.webKit, state: state)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.skipReceivedActions(strict: false)
		#expect(moves.value.value.isEmpty)
		#expect(responses.value.isEmpty)
		#expect(store.state.settings.webKitPages.listedSite(for: Base.url) == nil)

		await store.send(.automation(.ui(.approve(request.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(moves.value.value.map(\.1), [.webKit])
		expectNoDifference(moves.value.value.map(\.0), [Base.firstTab])
		#expect(store.state.settings.webKitPages.listedSite(for: Base.url) == "capturecontext.dev")
		guard case let .command(result) = responses.value.last else {
			Issue.record("A command result, not \(String(describing: responses.value.last))")
			return
		}
		expectNoDifference(result.status, .acceptedLoading)
	}

	@Test
	internal func aDeclinedMoveChangesNothing() async throws {
		let state = Self.state()
		let moves = Moves()
		let (store, responses) = Self.store(state, moves: moves)
		let request = Self.request(.webKit, state: state)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.send(.automation(.ui(.decline(request.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(moves.value.value.isEmpty)
		#expect(store.state.settings.webKitPages.listedSite(for: Base.url) == nil)
		expectNoDifference(responses.value.last, .failure(.approvalDeclined))
	}

	@Test
	internal func movingBackToChromiumTakesTheSiteOffTheList() async throws {
		var state = Self.state()
		state.settings.$webKitPages.withLock { _ = $0.add(Base.url) }
		let moves = Moves()
		let (store, _) = Self.store(state, current: .webKit, moves: moves)
		let request = Self.request(.chromium, state: state, current: .webKit)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.send(.automation(.ui(.approve(request.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(moves.value.value.map(\.1), [.chromium])
		#expect(store.state.settings.webKitPages.listedSite(for: Base.url) == nil)
	}

	@Test
	internal func aGrantWithoutBrowserAdminIsDenied() async throws {
		let state = Self.state(capabilities: [.read, .organize])
		let moves = Moves()
		let (store, responses) = Self.store(state, moves: moves)

		await store.send(.automation(.event(.host(.request(Self.request(.webKit, state: state))))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(moves.value.value.isEmpty)
		expectNoDifference(responses.value.last, .failure(.denied))
	}
}
