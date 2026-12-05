import BrowserAutomationClient
import BrowserCaptureClient
import BrowserCore
import ComposableArchitecture
import CustomDump
import Foundation
import Testing

@testable import AppFeature

/// DEV-866: an agent opens a tab whose page renders with no window at a size and pixel density it
/// chooses, or gives one to a tab that isn't shown, and showing the tab ends it.
@MainActor
@Suite
internal struct AutomationViewportFeatureTests {
	private typealias Base = AutomationManagementFeatureTests

	private static let phone: PageViewport = .init(width: 390, height: 844, scale: 3, mobile: true)

	private static func snapshot() -> BrowserSessionSnapshot {
		.init(navigation: .init(url: Base.url), revision: 1, documentRevision: 1)
	}

	/// What the engine was asked, and what it answers.
	private final class Engine: @unchecked Sendable {
		let calls = LockIsolated<[(BrowserCore.Tab.ID, PageViewport?)]>([])
		let closed = LockIsolated<[BrowserCore.Tab.ID]>([])
		let applied = LockIsolated<[BrowserCore.Tab.ID: PageViewportState]>([:])
		let failure = LockIsolated<PageViewportFailure?>(nil)
	}

	private static func store(
		_ state: AppFeature.State,
		engine: Engine
	) -> (TestStoreOf<AppFeature>, LockIsolated<[AutomationResult]>) {
		Base.store(state) {
			$0.browserEngine.snapshot = { _ in snapshot() }
			$0.browserEngine.openAuthorized = { _, authorize in
				guard authorize() else { throw AutomationFailure.denied }
			}
			$0.browserEngine.close = { id in engine.closed.withValue { $0.append(id) } }
			$0.browserCapture.viewportIsAvailable = { true }
			$0.browserCapture.setViewport = { id, viewport in
				engine.calls.withValue { $0.append((id, viewport)) }
				if let failure = engine.failure.value { throw failure }
				let state = viewport.map { PageViewportState(viewport: $0, input: .native) }
				engine.applied.withValue { $0[id] = state }
				return state
			}
			$0.browserCapture.viewport = { id in engine.applied.value[id] }
		}
	}

	private static func request(
		_ action: AutomationCommand.Action,
		target: UUID,
		state: AppFeature.State,
		url: URL? = nil,
		viewport: PageViewport?,
		id: UUID = UUID(84),
		operationID: UUID = UUID(83)
	) -> AutomationRequest {
		let client = state.automationPreferences.clients[0]
		let snapshots = Dictionary(uniqueKeysWithValues: state.workspace.tabs.map { ($0.id, snapshot()) })
		let items = AutomationInventoryBuilder.items(client: client, organization: state.workspace, snapshots: snapshots)
		return .init(
			id: id,
			clientID: client.id,
			sessionID: UUID(81),
			operation: .command(.init(
				operationID: operationID,
				action: action,
				targetID: target,
				expectedRevision: items.first { $0.id == target }?.revision ?? String(repeating: "0", count: 64),
				url: url,
				viewport: viewport
			))
		)
	}

	@Test
	internal func openTabRendersTheNewPageAtItsViewportAndTheInventoryListsIt() async throws {
		let state = Base.state()
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)
		let request = Self.request(.openTab, target: Base.first.rawValue, state: state, url: Base.url, viewport: Self.phone)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		guard case let .command(result) = responses.value.last else {
			Issue.record("A command result, not \(String(describing: responses.value.last))")
			return
		}
		let tabID = try #require(result.targetID.map(BrowserCore.Tab.ID.init(rawValue:)))
		let applied = PageViewportState(viewport: Self.phone, input: .native)
		expectNoDifference(result.viewport, applied)
		expectNoDifference(engine.calls.value.map(\.0), [tabID])
		expectNoDifference(store.state.automation.viewports[tabID], applied)
		#expect(store.state.workspace.tabs[id: tabID] != nil)

		// The inventory lists it while the engine has it.
		let client = store.state.automationPreferences.clients[0]
		let items = withDependencies {
			$0.browserCapture.viewport = { engine.applied.value[$0] }
		} operation: {
			store.state.automationTabViewports(AutomationInventoryBuilder.items(
				client: client,
				organization: store.state.workspace,
				snapshots: [tabID: Self.snapshot()]
			))
		}
		expectNoDifference(items.first { $0.id == tabID.rawValue }?.viewport, applied)
		expectNoDifference(items.first { $0.id == Base.secondTab.rawValue }?.viewport, nil)
	}

	@Test
	internal func aViewportTheEngineRefusesClosesTheNewPage() async throws {
		let state = Base.state()
		let engine = Engine()
		engine.failure.setValue(.unavailable)
		let (store, responses) = Self.store(state, engine: engine)
		let request = Self.request(.openTab, target: Base.first.rawValue, state: state, url: Base.url, viewport: Self.phone)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		expectNoDifference(responses.value.last, .failure(.unsupported))
		expectNoDifference(engine.closed.value, engine.calls.value.map(\.0))
		expectNoDifference(store.state.workspace.tabs.count, state.workspace.tabs.count)
		#expect(store.state.automation.viewports.isEmpty)
	}

	@Test
	internal func setViewportGivesAHiddenTabAViewportAndNullEndsIt() async throws {
		var state = Base.state()
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)

		await store.send(.automation(.event(.host(.request(
			Self.request(.setViewport, target: Base.secondTab.rawValue, state: state, viewport: Self.phone)
		)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		let applied = PageViewportState(viewport: Self.phone, input: .native)
		expectNoDifference(
			responses.value.last,
			.command(.init(operationID: UUID(83), status: .committed, targetID: Base.secondTab.rawValue, viewport: applied))
		)
		expectNoDifference(store.state.automation.viewports[Base.secondTab], applied)

		state = store.state
		await store.send(.automation(.event(.host(.request(
			Self.request(
				.setViewport,
				target: Base.secondTab.rawValue,
				state: state,
				viewport: nil,
				id: UUID(85),
				operationID: UUID(86)
			)
		)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(
			responses.value.last,
			.command(.init(operationID: UUID(86), status: .committed, targetID: Base.secondTab.rawValue))
		)
		expectNoDifference(engine.calls.value.map(\.1), [Self.phone, nil])
		#expect(store.state.automation.viewports.isEmpty)
	}

	@Test
	internal func aShownTabTakesNoViewport() async throws {
		let state = Base.state()
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)
		await store.send(.automation(.event(.host(.request(
			Self.request(.selectTab, target: Base.firstTab.rawValue, state: state, viewport: nil)
		)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(store.state.tabsOnScreen.contains(Base.firstTab))

		await store.send(.automation(.event(.host(.request(
			Self.request(
				.setViewport,
				target: Base.firstTab.rawValue,
				state: store.state,
				viewport: Self.phone,
				id: UUID(85),
				operationID: UUID(86)
			)
		)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(responses.value.last, .failure(.notInteractable))
		#expect(engine.calls.value.isEmpty)
	}

	@Test
	internal func aProfileHasAtMostEightViewports() async throws {
		var state = Base.state()
		let viewport = PageViewportState(viewport: Self.phone, input: .native)
		for index in 0..<PageViewport.maximumPerProfile {
			let id = BrowserCore.Tab.ID(rawValue: UUID(2000 + index))
			let tab = BrowserCore.Tab(id: id, profileID: Base.work, restoration: .init(title: "Page", url: Base.url))
			state.workspace.tabs.append(tab)
			state.main.sidebar.organization.tabs.append(tab)
			state.automation.viewports[id] = viewport
		}
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)

		await store.send(.automation(.event(.host(.request(
			Self.request(.openTab, target: Base.first.rawValue, state: state, url: Base.url, viewport: Self.phone)
		)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(responses.value.last, .failure(.limitExceeded))
		#expect(engine.calls.value.isEmpty)
	}

	@Test
	internal func showingTheTabEndsItsViewport() async throws {
		var state = Base.state()
		state.automation.viewports[Base.secondTab] = .init(viewport: Self.phone, input: .native)
		let engine = Engine()
		let (store, _) = Self.store(state, engine: engine)

		await store.send(.automation(.event(.host(.request(
			Self.request(.selectTab, target: Base.secondTab.rawValue, state: state, viewport: nil)
		)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(store.state.tabsOnScreen.contains(Base.secondTab))
		#expect(store.state.automation.viewports.isEmpty)
		expectNoDifference(engine.calls.value.map(\.0), [Base.secondTab])
		expectNoDifference(engine.calls.value.map(\.1), [nil])
	}
}
