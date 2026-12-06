@testable import AppFeature
import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport
import AppKit
import SwiftUI

/// Settings › MCP (DEV-1435): the Local assistants sheet as a pane, with Clients and each client
/// as pages. Moving the controls changes how they're reached, never what a grant holds.
@Suite(.dependencies, .timeLimit(.minutes(10)))
@MainActor
internal struct AgentsSettingsTests {
	private let organization: BrowserOrganization = IntegrationFeatureTests().fixture()

	// MARK: - Navigation

	@Test
	internal func aClientsPageOpensUnderClientsAndGoesBackToIt() async {
		let id = UUID(1)
		let store = TestStore(initialState: SettingsFeature.State(category: .general)) {
			SettingsFeature()
		}
		await store.send(.ui(.agentClientSelected(id))) {
			$0.category = .agents
			$0.selectedAgentClientID = id
			$0.page = .agentClient
		}

		// Back, ⌘[, ← and the swipe all send the page's parent.
		#expect(SettingsPage.agentClient.parent == .agentClients)
		await store.send(.ui(.pagePresented(.agentClients))) {
			$0.page = .agentClients
		}
		await store.send(.ui(.pagePresented(SettingsPage.agentClients.parent))) {
			$0.page = nil
		}
	}

	@Test
	internal func aClientsPageWithoutAClientOpensClients() async {
		let store = TestStore(initialState: SettingsFeature.State(category: .agents)) {
			SettingsFeature()
		}
		await store.send(.ui(.pagePresented(.agentClient))) {
			$0.page = .agentClients
		}
	}

	@Test
	internal func searchOpensClientsAndTheAgentsPane() async {
		let clock = TestClock()
		let store = TestStore(initialState: SettingsFeature.State(category: .general)) {
			SettingsFeature()
		} withDependencies: {
			$0.continuousClock = clock
		}
		await store.send(.ui(.searchResultChosen(.page(.agentClients)))) {
			$0.category = .agents
			$0.page = .agentClients
		}
		#expect(!SettingsCategory.searchIndex.contains { $0.destination == .page(.agentClient) })
		#expect(!SettingsCategory.advanced.searchIndex.contains { $0.title == String.localized(.appUI.automation.title) })
	}

	@Test
	internal func theSheetsOldAddressesOpenTheAgentsPane() throws {
		expectNoDifference(SettingsDestination(id: "automation"), .pane(.agents))
		expectNoDifference(SettingsDestination(id: "row/advanced/automation"), .pane(.agents))
		expectNoDifference(SettingsDestination(pane: "advanced", item: "automation"), .pane(.agents))
		expectNoDifference(SettingsDestination(pane: "Advanced", item: "Automation"), .pane(.agents))

		// The new pane and its page by their own addresses.
		let pane = try #require(URL(string: "arx://settings/agents"))
		expectNoDifference(SettingsAddress(pane), .destination("pane/agents"))
		let clients = try #require(URL(string: "arx://settings/agents/clients"))
		expectNoDifference(SettingsAddress(clients), .path(pane: "agents", item: "clients"))
		expectNoDifference(SettingsDestination(pane: "agents", item: "clients"), .page(.agentClients))
		expectNoDifference(SettingsDestination(id: SettingsDestination.page(.agentClients).id), .page(.agentClients))
		#expect(SettingsAddress.panes.contains(SettingsCategory.agents.rawValue))

		// The pane's name since 29 Nov, MCP, opens it and its pages; Agents still does.
		let mcp = try #require(URL(string: "arx://settings/mcp"))
		expectNoDifference(SettingsAddress(mcp), .destination("pane/agents"))
		let mcpClients = try #require(URL(string: "arx://settings/MCP/clients"))
		expectNoDifference(SettingsAddress(mcpClients), .path(pane: "agents", item: "clients"))
		expectNoDifference(SettingsDestination(pane: "mcp", item: "clients"), .page(.agentClients))
		expectNoDifference(SettingsCategory.agents.title, "MCP")
	}

	@Test
	internal func theAgentsRowsAreThePersonsOwn() {
		for entry in SettingsCategory.agents.searchIndex {
			#expect(entry.access.access != .agent, "\(entry.destination.id)")
		}
		#expect(SettingsPage.agentClients.access == .user)
		#expect(SettingsPage.agentClient.access == .user)
	}

	// MARK: - The app

	@Test
	internal func anAgentsSetupRequestOpensSettingsOnAgents() async {
		let store = store(clients: [])
		let request: AgentSetup.Request = .init(id: UUID(9), agent: .codex)
		await store.send(.automation(.event(.agentSetupRequested(request)))) {
			$0.automation.pendingAgentSetup = request
		}
		await store.receive(\.ui.openSettings) {
			$0.settingsIsOpen = true
		}
		await store.receive(\.settings.ui.categorySelected) {
			$0.settings.category = .agents
		}
		#expect(store.state.agentsSettingsAreShown)
	}

	@Test
	internal func revokingTheClientWhosePageIsOpenGoesBackToClients() async {
		let revoked = client(1, scopes: [.profile(organization.profiles[0].id)])
		let other = client(2)
		let store = store(clients: [revoked, other])
		await store.send(.settings(.ui(.agentClientSelected(revoked.id)))) {
			$0.settings.category = .agents
			$0.settings.selectedAgentClientID = revoked.id
			$0.settings.page = .agentClient
		}
		await store.send(.automation(.ui(.revokeClient(revoked.id)))) {
			$0.automationPreferences.clients = [other]
			$0.settings.page = .agentClients
			$0.settings.selectedAgentClientID = nil
		}
	}

	@Test
	internal func clientsPlusOpensAddClientOnlyWhileTheServerRuns() async throws {
		// The bar's "+" asks the app, which opens the same form the list's row did.
		let organization = IntegrationFeatureTests().fixture()
		#expect(SettingsAddTarget(page: .agentClients) == .agentClient)
		let settings = Store(initialState: SettingsFeature.State()) { SettingsFeature() }
		#expect(SettingsAddTarget.agentClient.isDisabled(settings, organization: organization, canAddAgentClient: false))
		#expect(!SettingsAddTarget.agentClient.isDisabled(settings, organization: organization, canAddAgentClient: true))
		#expect(SettingsAddTarget.agentClient.action(organization: organization).isUI)

		let store = store(clients: [])
		await store.send(.settings(SettingsAddTarget.agentClient.action(organization: organization)))
		await store.receive(\.automation.ui.newClient) {
			$0.automation.isAddingClient = true
		}
	}

	@Test
	internal func theCredentialShownOnceGoesWhenSettingsLeavesAgents() async {
		var state = appState(clients: [])
		state.settingsIsOpen = true
		state.settings.category = .agents
		state.automation.configuration = "fixture configuration"
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: { $0.uuid = .incrementing }
		store.exhaustivity = .off(showSkippedAssertions: false)

		// Clients and a client's page are inside the pane: it stays.
		await store.send(.settings(.ui(.pagePresented(.agentClients))))
		expectNoDifference(store.state.automation.configuration, "fixture configuration")
		await store.send(.settings(.ui(.categorySelected(.general)))) {
			$0.automation.configuration = nil
		}
	}

	// MARK: - Permitted context

	@Test
	internal func profilesStartOpenAndSpacesAndFavoritesClosed() {
		var outline = AutomationContextOutline()
		let profile = organization.profiles[0].id
		let space = organization.spaces[0].id
		#expect(outline.isExpanded(.profile(profile)))
		#expect(!outline.isExpanded(.space(space)))
		#expect(!outline.isExpanded(.favorites(profile)))

		outline.setExpanded(.space(space), true)
		outline.setExpanded(.profile(profile), false)
		#expect(outline.isExpanded(.space(space)))
		#expect(!outline.isExpanded(.profile(profile)))

		// Back to how they start, it keeps nothing.
		outline.setExpanded(.space(space), false)
		outline.setExpanded(.profile(profile), true)
		expectNoDifference(outline, AutomationContextOutline())
	}

	@Test
	internal func openingARowChangesNoGrant() async {
		let granted = client(1, scopes: [.profile(organization.profiles[0].id)])
		let store = store(clients: [granted])
		let space = organization.spaces[0].id
		let preferences = store.state.automationPreferences
		await store.send(.automation(.ui(.contextExpanded(.space(space), true)))) {
			$0.automation.contextOutline.setExpanded(.space(space), true)
		}
		await store.send(.automation(.ui(.contextExpanded(.profile(organization.profiles[0].id), false)))) {
			$0.automation.contextOutline.setExpanded(.profile(organization.profiles[0].id), false)
		}
		expectNoDifference(store.state.automationPreferences, preferences)
	}

	@Test
	internal func aSpaceRowSaysHowManyTabsItHasAndHowManyAreChosen() throws {
		let tree = AutomationContextTree(organization)
		let profile = try #require(tree.profiles.first)
		let space = try #require(profile.spaces.first { !$0.tabs.isEmpty })
		let tab = try #require(space.tabs.first)
		let count = space.tabs.count

		// Every listed tab is in its space's row, in the organization's order.
		let listed = tree.profiles.flatMap { $0.spaces.flatMap(\.tabs) + $0.favorites }.map(\.id)
		expectNoDifference(
			listed.sorted { $0.rawValue.uuidString < $1.rawValue.uuidString },
			organization.tabs.filter { AutomationAccess.location(of: $0.id, in: organization) != nil }.map(\.id)
				.sorted { $0.rawValue.uuidString < $1.rawValue.uuidString }
		)

		expectNoDifference(AutomationContextTree.summary(of: space, scopes: []), .tabs(count))
		expectNoDifference(
			AutomationContextTree.summary(
				of: space,
				scopes: [.tab(tab.id, profileID: tab.tab.profileID, location: tab.location)]
			),
			.chosen(1, of: count)
		)
		expectNoDifference(
			AutomationContextTree.summary(of: space, scopes: [.space(space.id, profileID: space.space.profileID)]),
			.included(count)
		)
		expectNoDifference(
			AutomationContextTree.summary(of: space, scopes: [.profile(profile.profile.id)]),
			.included(count)
		)
	}

	// MARK: - Helpers

	private func client(
		_ number: Int,
		scopes: [AutomationScope] = []
	) -> AutomationClient {
		.init(
			id: UUID(100 + number),
			name: "Agent \(number)",
			credentialDigest: String(repeating: "a", count: 64),
			scopes: scopes,
			capabilities: [.read],
			grantRevision: UUID(200 + number)
		)
	}

	private func appState(clients: [AutomationClient]) -> AppFeature.State {
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: clients)
		)
		state.automation.socketPath = "/tmp/arx-agents.sock"
		return state
	}

	private func store(clients: [AutomationClient]) -> TestStoreOf<AppFeature> {
		let store = TestStore(initialState: appState(clients: clients)) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		return store
	}
}

/// The app's Agents pane places the row every Agents search result scrolls to (DEV-1435).
@MainActor
@Suite(.renderTurn, .dependencies)
internal struct AgentsPaneAnchorTests {
	@Test
	internal func theAppsAgentsPanePlacesEverySearchedRow() throws {
		let organization = IntegrationFeatureTests().fixture()
		var state = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
		state.settingsIsOpen = true
		state.settings.category = .agents
		let store = Store(initialState: state) { EmptyReducer<AppFeature.State, AppFeature.Action>() }
		let sink = AgentsAnchorSink()
		let size = CGSize(width: SettingsWindowSize.width, height: 4000)
		let host = NSHostingView(
			rootView: AppSettingsView(store: store)
				.onPreferenceChange(SettingsAnchorsKey.self) { anchors in
					MainActor.assumeIsolated { sink.anchors.formUnion(anchors) }
				}
		)
		host.frame = .init(origin: .zero, size: size)
		let window = NSWindow(
			contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: size),
			styleMask: [.titled, .fullSizeContentView],
			backing: .buffered,
			defer: false
		)
		window.isReleasedWhenClosed = false
		window.contentView = host
		for _ in 0..<6 {
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: .now.addingTimeInterval(0.05))
		}
		window.close()
		let expected = Set(SettingsCategory.agents.searchIndex.compactMap(\.destination.anchor))
		#expect(!expected.isEmpty)
		expectNoDifference(expected.subtracting(sink.anchors), [])
	}
}

private final class AgentsAnchorSink {
	var anchors: Set<SettingsAnchor> = []
}
