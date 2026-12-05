import AppUI
import BrowserAutomationClient
import BrowserCaptureClient
import BrowserCore
import BrowserEngineClient
import ComposableArchitecture
import CustomDump
import Foundation
import Testing

@testable import AppFeature

/// DEV-867 and DEV-868: an agent works in its own background space, pages with no window that
/// leave the person's windows, selection, focus and spaces as they were, and each request says
/// where it acts.
@MainActor
@Suite
internal struct AgentSpaceFeatureTests {
	private typealias Base = AutomationManagementFeatureTests

	private static let session: UUID = UUID(81)

	private static func snapshot() -> BrowserSessionSnapshot {
		.init(navigation: .init(url: Base.url), revision: 1, documentRevision: 1)
	}

	/// What the engine was asked.
	private final class Engine: @unchecked Sendable {
		let opened = LockIsolated<[BrowserCore.Tab]>([])
		let closed = LockIsolated<[BrowserCore.Tab.ID]>([])
		let viewports = LockIsolated<[BrowserCore.Tab.ID: PageViewport?]>([:])
		let commands = LockIsolated<[(BrowserCore.Tab.ID, BrowserEngineClient.Command)]>([])
		let unloaded = LockIsolated<[BrowserCore.Tab.ID]>([])
	}

	private static func store(
		_ state: AppFeature.State,
		engine: Engine,
		dependencies: @escaping (inout DependencyValues) -> Void = { _ in }
	) -> (TestStoreOf<AppFeature>, LockIsolated<[AutomationResult]>) {
		Base.store(state) {
			$0.browserEngine.snapshot = { _ in snapshot() }
			$0.browserEngine.openAuthorized = { tab, authorize in
				guard authorize() else { throw AutomationFailure.denied }
				engine.opened.withValue { $0.append(tab) }
			}
			$0.browserEngine.commandAuthorized = { id, _, command, authorize in
				guard authorize() else { throw AutomationFailure.denied }
				engine.commands.withValue { $0.append((id, command)) }
			}
			$0.browserEngine.close = { id in engine.closed.withValue { $0.append(id) } }
			$0.browserEngine.unloadTab = { id, _ in
				engine.unloaded.withValue { $0.append(id) }
				return .unloaded
			}
			$0.browserCapture.viewportIsAvailable = { true }
			$0.browserCapture.setViewport = { id, viewport in
				engine.viewports.withValue { $0[id] = viewport }
				return viewport.map { PageViewportState(viewport: $0, input: .native) }
			}
			dependencies(&$0)
		}
	}

	private static func client(_ state: AppFeature.State) -> AutomationClient {
		state.automationPreferences.clients[0]
	}

	/// A command at its target's revision as the client sees it now.
	private static func request(
		_ action: AutomationCommand.Action,
		target: UUID,
		state: AppFeature.State,
		number: Int,
		url: URL? = nil,
		destination: UUID? = nil,
		focus: Bool = false,
		named: AutomationTarget? = nil
	) -> AutomationRequest {
		let client = client(state)
		let snapshots = Dictionary(uniqueKeysWithValues: state.automationTabIDs.map { ($0, snapshot()) })
		let items = state.automationInventoryItems(client: client, snapshots: snapshots)
		return .init(
			id: UUID(5000 + number),
			clientID: client.id,
			sessionID: session,
			operation: .command(.init(
				operationID: UUID(6000 + number),
				action: action,
				targetID: target,
				expectedRevision: items.first { $0.id == target }?.revision ?? String(repeating: "0", count: 64),
				destinationID: destination,
				destinationRevision: destination.flatMap { id in items.first { $0.id == id }?.revision },
				url: url,
				focus: focus,
				target: named
			))
		)
	}

	private static func send(
		_ request: AutomationRequest,
		to store: TestStoreOf<AppFeature>
	) async {
		await store.send(.automation(.event(.host(.request(request)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
	}

	/// Opens `count` background tabs in the work profile and returns their IDs.
	private static func openBackground(
		_ count: Int,
		store: TestStoreOf<AppFeature>,
		responses: LockIsolated<[AutomationResult]>,
		from number: Int = 0
	) async throws -> [BrowserCore.Tab.ID] {
		var ids: [BrowserCore.Tab.ID] = []
		for index in 0..<count {
			let url = URL(string: "https://capturecontext.dev/\(index)")!
			await send(
				request(.openTab, target: Base.work.rawValue, state: store.state, number: number + index, url: url, named: .background),
				to: store
			)
			guard case let .command(result) = responses.value.last, let id = result.targetID else {
				Issue.record("A command result, not \(String(describing: responses.value.last))")
				return ids
			}
			ids.append(.init(rawValue: id))
		}
		return ids
	}

	@Test
	internal func anAgentOpensThreeBackgroundTabsAndThePersonsWindowsStayAsTheyWere() async throws {
		let state = Base.state()
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)

		let ids = try await Self.openBackground(3, store: store, responses: responses)
		expectNoDifference(ids.count, 3)

		// Nothing of the person's changed: their spaces, tabs, selection, window and focus.
		expectNoDifference(store.state.workspace, state.workspace)
		expectNoDifference(store.state.main.sidebar.spaceID, state.main.sidebar.spaceID)
		expectNoDifference(store.state.main.sidebar.organization, state.main.sidebar.organization)
		expectNoDifference(store.state.focusedWindowID, state.focusedWindowID)
		expectNoDifference(store.state.tabsOnScreen, state.tabsOnScreen)

		// One background space, the agent's, with the three pages at a laptop's viewport.
		let space = try #require(store.state.automation.agentSpaces.first)
		expectNoDifference(store.state.automation.agentSpaces.count, 1)
		expectNoDifference(space.clientID, UUID(80))
		expectNoDifference(space.profileID, Base.work)
		expectNoDifference(Array(space.tabs.ids), ids)
		#expect(space.tabs.allSatisfy { $0.automationClientID == UUID(80) })
		for id in ids {
			expectNoDifference(engine.viewports.value[id], .some(AgentSpace.defaultViewport))
			#expect(store.state.automation.viewports[id] != nil)
		}

		// The inventory lists them, and the space, as the background target; the person's as user.
		let client = Self.client(store.state)
		let items = store.state.automationInventoryItems(
			client: client,
			snapshots: Dictionary(uniqueKeysWithValues: store.state.automationTabIDs.map { ($0, Self.snapshot()) })
		)
		for id in ids {
			let item = items.first { $0.id == id.rawValue }
			expectNoDifference(item?.target, .background)
			expectNoDifference(item?.spaceID, space.id.rawValue)
		}
		expectNoDifference(items.first { $0.id == space.id.rawValue }?.title, "Agent")
		expectNoDifference(items.first { $0.id == space.id.rawValue }?.target, .background)
		expectNoDifference(items.first { $0.id == Base.firstTab.rawValue }?.target, .user)
		expectNoDifference(items.first { $0.id == Base.first.rawValue }?.target, .user)

		// Every ordinary window's Agents list shows the agent and its tabs.
		expectNoDifference(store.state.main.agents.map(\.name), ["Agent"])
		expectNoDifference(store.state.main.agents.first?.tabs.map(\.id), ids)
		#expect(store.state.main.agents.first?.tabs.allSatisfy(\.isBackground) == true)
	}

	@Test
	internal func theAgentWorksOnABackgroundTabWithTabAndPageTools() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(1, store: store, responses: responses)
		let tab = try #require(ids.first)

		let navigate = Self.request(
			.navigate,
			target: tab.rawValue,
			state: store.state,
			number: 10,
			url: URL(string: "https://capturecontext.dev/next")!,
			named: .background
		)
		await Self.send(navigate, to: store)
		expectNoDifference(
			responses.value.last,
			.command(.init(operationID: UUID(6010), status: .acceptedLoading, targetID: tab.rawValue))
		)
		expectNoDifference(engine.commands.value.map(\.0), [tab])

		// The page's navigation reaches the tab's title and address, and no window.
		var navigation = BrowserNavigation(url: URL(string: "https://capturecontext.dev/next")!)
		navigation.title = "Next"
		await store.send(.automation(.event(.backgroundNavigated(tab, navigation))))
		expectNoDifference(store.state.automationTab(tab)?.displayTitle, "Next")
		expectNoDifference(store.state.workspace, Base.state().workspace)
	}

	@Test
	internal func whatDoesntApplyToABackgroundTabIsTheWrongTarget() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let tab = try #require(try await Self.openBackground(1, store: store, responses: responses).first)

		await Self.send(Self.request(.selectTab, target: tab.rawValue, state: store.state, number: 10), to: store)
		expectNoDifference(responses.value.last, .failure(.wrongTarget))

		await Self.send(
			Self.request(.pinTab, target: tab.rawValue, state: store.state, number: 11, destination: Base.first.rawValue),
			to: store
		)
		expectNoDifference(responses.value.last, .failure(.wrongTarget))

		// A named target must be the tab's.
		await Self.send(Self.request(.reload, target: tab.rawValue, state: store.state, number: 12, named: .user), to: store)
		expectNoDifference(responses.value.last, .failure(.wrongTarget))
		await Self.send(
			Self.request(.reload, target: Base.firstTab.rawValue, state: store.state, number: 13, named: .background),
			to: store
		)
		expectNoDifference(responses.value.last, .failure(.wrongTarget))

		// moveToUser is for background tabs, sendToBackground for the person's.
		await Self.send(Self.request(.moveToUser, target: Base.firstTab.rawValue, state: store.state, number: 14), to: store)
		expectNoDifference(responses.value.last, .failure(.wrongTarget))
		#expect(engine.commands.value.isEmpty)
	}

	@Test
	internal func anAgentKeepsAtMostFourBackgroundTabsInAProfile() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(AgentSpace.maximumTabs, store: store, responses: responses)
		expectNoDifference(ids.count, AgentSpace.maximumTabs)

		await Self.send(
			Self.request(.openTab, target: Base.work.rawValue, state: store.state, number: 20, url: Base.url, named: .background),
			to: store
		)
		expectNoDifference(responses.value.last, .failure(.limitExceeded))
		expectNoDifference(engine.opened.value.count, AgentSpace.maximumTabs)
	}

	@Test
	internal func backgroundTabsShareTheProfilesViewports() async throws {
		var state = Base.state()
		let viewport = PageViewportState(viewport: AgentSpace.defaultViewport, input: .native)
		for index in 0..<PageViewport.maximumPerProfile {
			let id = BrowserCore.Tab.ID(rawValue: UUID(2000 + index))
			let tab = BrowserCore.Tab(id: id, profileID: Base.work, restoration: .init(title: "Page", url: Base.url))
			state.workspace.tabs.append(tab)
			state.main.sidebar.organization.tabs.append(tab)
			state.automation.viewports[id] = viewport
		}
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)
		await Self.send(
			Self.request(.openTab, target: Base.work.rawValue, state: state, number: 0, url: Base.url, named: .background),
			to: store
		)
		expectNoDifference(responses.value.last, .failure(.limitExceeded))
		#expect(engine.opened.value.isEmpty)
	}

	@Test
	internal func closeTabEndsABackgroundPage() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(2, store: store, responses: responses)

		await Self.send(Self.request(.closeTab, target: ids[0].rawValue, state: store.state, number: 10), to: store)
		expectNoDifference(responses.value.last, .command(.init(operationID: UUID(6010), status: .committed)))
		expectNoDifference(store.state.automation.agentSpaces.first.map { Array($0.tabs.ids) }, [ids[1]])
		#expect(engine.closed.value.contains(ids[0]))
		#expect(store.state.automation.viewports[ids[0]] == nil)
	}

	@Test
	internal func theAgentsLastConnectionEndingClosesItsBackgroundTabs() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(3, store: store, responses: responses)

		await store.send(.automation(.event(.host(.disconnected(sessionID: Self.session)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(store.state.automation.agentSpaces.isEmpty)
		expectNoDifference(Set(engine.closed.value), Set(ids))
		#expect(store.state.main.agents.isEmpty)
	}

	@Test
	internal func aSpaceThePersonLetStayOutlivesTheConnection() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(2, store: store, responses: responses)
		let space = try #require(store.state.automation.agentSpaces.first)

		// It asks every time, whatever the client's policy.
		let keep = Self.request(.keepBackground, target: space.id.rawValue, state: store.state, number: 10)
		await store.send(.automation(.event(.host(.request(keep)))))
		await store.skipReceivedActions(strict: false)
		#expect(store.state.automation.agentSpaces.first?.keepsAfterDisconnect == false)
		await store.send(.automation(.ui(.approve(keep.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(
			responses.value.last,
			.command(.init(operationID: UUID(6010), status: .committed, targetID: space.id.rawValue))
		)

		await store.send(.automation(.event(.host(.disconnected(sessionID: Self.session)))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.automation.agentSpaces.first.map { Array($0.tabs.ids) }, ids)
		#expect(engine.closed.value.isEmpty)
	}

	@Test
	internal func takeOverMovesTheTabIntoTheWindowsSpaceAndEndsItsViewport() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(2, store: store, responses: responses)

		await store.send(.main(.delegate(.agents(.takeOver(ids[0])))))
		await store.finish()
		await store.skipReceivedActions(strict: false)

		let taken = try #require(store.state.workspace.tabs[id: ids[0]])
		#expect(store.state.workspace.spaces[id: Base.first]?.unpinnedTabs.contains(ids[0]) == true)
		expectNoDifference(taken.automationClientID, nil)
		expectNoDifference(store.state.automation.agentSpaces.first.map { Array($0.tabs.ids) }, [ids[1]])
		#expect(store.state.automation.viewports[ids[0]] == nil)
		expectNoDifference(engine.viewports.value[ids[0]], .some(nil))
		expectNoDifference(store.state.main.sidebar.organization.tabs[id: ids[0]], taken)
	}

	@Test
	internal func moveToUserHandsATabToTheSpaceItNames() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let tab = try #require(try await Self.openBackground(1, store: store, responses: responses).first)

		await Self.send(
			Self.request(.moveToUser, target: tab.rawValue, state: store.state, number: 10, destination: Base.second.rawValue),
			to: store
		)
		expectNoDifference(
			responses.value.last,
			.command(.init(operationID: UUID(6010), status: .committed, targetID: tab.rawValue))
		)
		#expect(store.state.workspace.spaces[id: Base.second]?.unpinnedTabs.contains(tab) == true)
		#expect(store.state.automation.agentSpaces.first?.tabs.isEmpty == true)

		// Without focus the person's view stays where it was.
		expectNoDifference(store.state.main.sidebar.spaceID, Base.first)
	}

	@Test
	internal func sendToBackgroundAsksThenTakesTheTabOutOfThePersonsSpace() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)

		let request = Self.request(.sendToBackground, target: Base.secondTab.rawValue, state: store.state, number: 0)
		await store.send(.automation(.event(.host(.request(request)))))
		await store.skipReceivedActions(strict: false)
		#expect(store.state.workspace.tabs[id: Base.secondTab] != nil)

		await store.send(.automation(.ui(.approve(request.id))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		expectNoDifference(
			responses.value.last,
			.command(.init(operationID: UUID(6000), status: .committed, targetID: Base.secondTab.rawValue))
		)
		#expect(store.state.workspace.tabs[id: Base.secondTab] == nil)
		#expect(store.state.workspace.spaces[id: Base.second]?.unpinnedTabs.isEmpty == true)
		expectNoDifference(store.state.automation.agentSpaces.first.map { Array($0.tabs.ids) }, [Base.secondTab])
		expectNoDifference(engine.viewports.value[Base.secondTab], .some(AgentSpace.defaultViewport))
		#expect(!engine.closed.value.contains(Base.secondTab))
	}

	@Test
	internal func stopPausesTheAgentAndClosesItsBackgroundTabs() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(3, store: store, responses: responses)

		await store.send(.main(.delegate(.agents(.stop(UUID(80))))))
		await store.finish()
		await store.skipReceivedActions(strict: false)
		#expect(store.state.automation.agentSpaces.isEmpty)
		expectNoDifference(Set(engine.closed.value), Set(ids))
		#expect(store.state.automationPreferences.clients[0].isPaused)
		#expect(store.state.main.agents.isEmpty)
	}

	@Test
	internal func previewPicturesTheBackgroundTabInTheWindowThatAsked() async throws {
		let clock = TestClock()
		let engine = Engine()
		let picture = Data([0x89, 0x50, 0x4E, 0x47])
		let (store, responses) = Self.store(Base.state(), engine: engine) {
			$0.continuousClock = clock
			$0.browserCapture.captureAuthorized = { request, _ in
				.init(
					request: request,
					documentID: "document",
					image: .init(png: picture, width: 1280, height: 800),
					viewportWidth: 1280,
					viewportHeight: 800,
					deviceScale: 1,
					wasLoading: false
				)
			}
		}
		let tab = try #require(try await Self.openBackground(1, store: store, responses: responses).first)

		await store.send(.main(.delegate(.agents(.preview(tab)))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.main.agentPreview, SidebarAgentPreview(tabID: tab, image: picture))

		await store.send(.main(.delegate(.agents(.preview(nil)))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(store.state.main.agentPreview, nil)
		await store.finish()
	}

	@Test
	internal func criticalMemoryPressureUnloadsIdleBackgroundTabsFirst() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine)
		let ids = try await Self.openBackground(2, store: store, responses: responses)

		await store.send(.tabLifecycle(.event(.memoryPressureChanged(.critical))))
		await store.skipReceivedActions(strict: false)
		expectNoDifference(Set(engine.unloaded.value.prefix(2)), Set(ids))
	}

	@Test
	internal func aGrantLimitedToTheBackgroundSeesAndActsOnlyThere() async throws {
		var state = Base.state()
		state.automationPreferences.clients[0].backgroundOnly = true
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)

		// The person's spaces and tabs aren't there for it.
		let client = Self.client(state)
		let items = state.automationInventoryItems(client: client, snapshots: [:])
		expectNoDifference(items.map(\.kind), [.profile])
		#expect(state.automationWindows(for: client).isEmpty)
		await Self.send(Self.request(.reload, target: Base.firstTab.rawValue, state: state, number: 0), to: store)
		expectNoDifference(responses.value.last, .failure(.denied))

		// Its own background tabs are.
		let ids = try await Self.openBackground(1, store: store, responses: responses, from: 1)
		expectNoDifference(ids.count, 1)
		let tab = try #require(ids.first)
		await Self.send(Self.request(.moveToUser, target: tab.rawValue, state: store.state, number: 10), to: store)
		expectNoDifference(responses.value.last, .failure(.denied))
	}

	@Test
	internal func aBackgroundSpaceNeedsAWholeProfileGrant() async throws {
		var state = Base.state()
		state.automationPreferences.clients[0].scopes = [.space(Base.first, profileID: Base.work)]
		let engine = Engine()
		let (store, responses) = Self.store(state, engine: engine)
		await Self.send(
			Self.request(.openTab, target: Base.first.rawValue, state: state, number: 0, url: Base.url, named: .background),
			to: store
		)
		expectNoDifference(responses.value.last, .failure(.denied))
		#expect(engine.opened.value.isEmpty)
	}

	@Test
	internal func focusWaitsWhileThePersonTypes() async throws {
		let engine = Engine()
		let (store, responses) = Self.store(Base.state(), engine: engine) {
			$0.keyboardActivity = .init { 0.5 }
		}
		await Self.send(Self.request(.selectTab, target: Base.secondTab.rawValue, state: store.state, number: 0), to: store)
		expectNoDifference(responses.value.last, .failure(.userTyping))
		#expect(!store.state.tabsOnScreen.contains(Base.secondTab))

		// A background tab takes no focus, so it opens while they type.
		let ids = try await Self.openBackground(1, store: store, responses: responses, from: 1)
		expectNoDifference(ids.count, 1)
	}

	@Test
	internal func theAgentsListShowsWhichOfThePersonsTabsAnAgentDrives() {
		var state = Base.state()
		state.automation.presence[Base.firstTab] = .init(
			clientID: UUID(80),
			activeRequests: [UUID(9): UUID(80)],
			lastActed: Date(timeIntervalSince1970: 100)
		)
		let agents = state.sidebarAgents
		expectNoDifference(agents.map(\.name), ["Agent"])
		expectNoDifference(agents.first?.tabs.map(\.id), [Base.firstTab])
		expectNoDifference(agents.first?.tabs.first?.isBackground, false)
		expectNoDifference(agents.first?.tabs.first?.isDriven, true)
	}
}
