@testable import AppFeature
import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport

/// Agent permission presets (DEV-1421): what choosing one changes, and what it never does.
@Suite(.dependencies, .timeLimit(.minutes(1)))
@MainActor
internal struct AutomationPresetFeatureTests {
	private static let reading: Set<AutomationCapability> = [.read, .screenshots, .pageContent]
	private static let acting: Set<AutomationCapability> = reading.union([.interact, .organize, .downloads, .signIn])
	private static let everything: Set<AutomationCapability> = acting.union([.history, .browserAdmin, .files])
	private static let developer: Set<AutomationCapability> = [.devtools, .networkDetails, .script]

	private let personal: Profile.ID
	private let work: Profile.ID = .init(rawValue: UUID(90))
	private let organization: BrowserOrganization

	internal init() {
		var organization = IntegrationFeatureTests().fixture()
		organization.profiles.append(.init(id: work, name: "Work"))
		self.organization = organization
		self.personal = organization.profiles[0].id
	}

	@Test
	internal func aNewClientFollowsThePresetsAndHoldsNothingUntilItHasAScope() async throws {
		let store = store(clients: [], socket: true)
		await store.send(.automation(.ui(.clientName("Claude"))))
		await store.send(.automation(.ui(.addClient)))
		await store.receive(\.automation.event.clientCreated)
		var client = try #require(store.state.automationPreferences.clients.first)
		#expect(client.followsPresets)
		expectNoDifference(client.capabilities, [])
		expectNoDifference(client.approvalPolicy, .alwaysAsk)

		// The person's tick is what grants: Standard, the default, for that profile.
		client.scopes = [.profile(personal)]
		await store.send(.automation(.ui(.updateClient(client))))
		await store.finish()
		client = try #require(store.state.automationPreferences.clients.first)
		#expect(client.followsPresets)
		expectNoDifference(client.capabilities, Self.acting)
		expectNoDifference(client.approvalPolicy, .destructiveOnly)

		// And unticking it takes everything back.
		client.scopes = []
		await store.send(.automation(.ui(.updateClient(client))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients.first?.capabilities, [])
		expectNoDifference(store.state.automationPreferences.clients.first?.approvalPolicy, .alwaysAsk)
	}

	@Test
	internal func aHeadlessRunsClientDoesNotFollowThePresets() async throws {
		let store = store(clients: [], socket: true)
		await store.send(.automation(.ui(.unattended)))
		await store.send(.automation(.ui(.clientName("Headless"))))
		await store.send(.automation(.ui(.addClient)))
		await store.receive(\.automation.event.clientCreated)
		var client = try #require(store.state.automationPreferences.clients.first)
		#expect(!client.followsPresets)

		client.scopes = [.profile(personal)]
		await store.send(.automation(.ui(.updateClient(client))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients.first?.capabilities, [])
	}

	@Test
	internal func choosingAPresetNeverChangesAHandMadeGrant() async throws {
		let handMade = client(1, capabilities: [.read, .history], policy: .alwaysAsk, scopes: [.profile(personal)])
		let follower = client(2, following: true, scopes: [.profile(personal)])
		let store = store(clients: [handMade, follower])

		for preset in AutomationPreset.allCases.reversed() {
			await store.send(.automation(.ui(.preset(preset))))
			await store.finish()
			expectNoDifference(store.state.automationPreferences.preset, preset)
			expectNoDifference(store.state.automationPreferences.clients[0], handMade, "\(preset)")
			expectNoDifference(
				store.state.automationPreferences.clients[1].capabilities,
				preset.capabilities(developerMode: false),
				"\(preset)"
			)
			expectNoDifference(store.state.automationPreferences.clients[1].approvalPolicy, preset.approvalPolicy)
		}

		await store.send(.automation(.ui(.profilePreset(personal, .full))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0], handMade)
		expectNoDifference(store.state.automationPreferences.clients[1].capabilities, Self.everything)
	}

	@Test
	internal func aProfilesOwnPresetAppliesThereAndNeverWidensAnotherProfile() async throws {
		let personalOnly = client(1, following: true, scopes: [.profile(personal)])
		let workOnly = client(2, following: true, scopes: [.profile(work)])
		let both = client(3, following: true, scopes: [.profile(personal), .profile(work)])
		let store = store(clients: [personalOnly, workOnly, both])

		// Work gets wider than the rest: only the client that reaches nothing but Work widens.
		await store.send(.automation(.ui(.profilePreset(work, .full))))
		await store.finish()
		var clients = store.state.automationPreferences.clients
		expectNoDifference(store.state.automationPreferences.profilePresets, [.init(profileID: work, preset: .full)])
		expectNoDifference(clients[0], personalOnly.resolved(.standard))
		expectNoDifference(clients[1].capabilities, Self.everything)
		expectNoDifference(clients[1].approvalPolicy, .never)
		expectNoDifference(clients[2].capabilities, Self.acting)
		expectNoDifference(clients[2].approvalPolicy, .destructiveOnly)

		// Work gets more careful: the client that reaches both follows the careful one.
		await store.send(.automation(.ui(.profilePreset(work, .readOnly))))
		await store.finish()
		clients = store.state.automationPreferences.clients
		expectNoDifference(clients[0].capabilities, Self.acting)
		expectNoDifference(clients[1].capabilities, Self.reading)
		expectNoDifference(clients[2].capabilities, Self.reading)
		expectNoDifference(clients[2].approvalPolicy, .alwaysAsk)

		// Same as all profiles again.
		await store.send(.automation(.ui(.profilePreset(work, nil))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.profilePresets, [])
		expectNoDifference(store.state.automationPreferences.clients.map(\.capabilities), [Self.acting, Self.acting, Self.acting])
	}

	@Test
	internal func aPresetChangeEndsWhatWasBoundToTheOldGrantOfFollowersOnly() async throws {
		let handMade = client(1, capabilities: Self.acting, policy: .alwaysAsk, scopes: [.profile(personal)])
		let follower = client(2, following: true, scopes: [.profile(personal)])
		let store = store(clients: [handMade, follower])

		await store.send(.automation(.ui(.preset(.readOnly))))
		await store.receive(\.automation.event.presetGrantsChanged, [follower.id])
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0].grantRevision, handMade.grantRevision)
		#expect(store.state.automationPreferences.clients[1].grantRevision != follower.grantRevision)

		// Choosing the same preset again changes nothing and sends nothing.
		let before = store.state.automationPreferences
		await store.send(.automation(.ui(.preset(.readOnly))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences, before)
	}

	@Test
	internal func changingAClassOrThePolicyByHandMakesTheGrantCustom() async throws {
		let follower = client(1, following: true, scopes: [.profile(personal)])
		let store = store(clients: [follower])

		var edited = store.state.automationPreferences.clients[0]
		edited.capabilities.insert(.history)
		await store.send(.automation(.ui(.updateClient(edited))))
		await store.finish()
		var stored = store.state.automationPreferences.clients[0]
		#expect(!stored.followsPresets)
		expectNoDifference(stored.capabilities, Self.acting.union([.history]))
		expectNoDifference(stored.matchingPreset(developerMode: false), nil)

		// From then on the presets leave it alone.
		await store.send(.automation(.ui(.preset(.full))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0], stored)

		// A policy change alone does the same.
		await store.send(.automation(.ui(.clientPreset(follower.id, nil))))
		await store.finish()
		#expect(store.state.automationPreferences.clients[0].followsPresets)
		edited = store.state.automationPreferences.clients[0]
		edited.approvalPolicy = .alwaysAsk
		await store.send(.automation(.ui(.updateClient(edited))))
		await store.finish()
		stored = store.state.automationPreferences.clients[0]
		#expect(!stored.followsPresets)
		expectNoDifference(stored.approvalPolicy, .alwaysAsk)
		expectNoDifference(stored.capabilities, Self.everything)

		// A copy of the client from before, still marked as following, can't put it back.
		var stale = follower
		stale.allowsFocusedTab = true
		await store.send(.automation(.ui(.updateClient(stale))))
		await store.finish()
		#expect(!store.state.automationPreferences.clients[0].followsPresets)
		expectNoDifference(store.state.automationPreferences.clients[0].capabilities, follower.capabilities)

		// The focused-tab switch and the scopes are not part of a preset.
		await store.send(.automation(.ui(.clientPreset(follower.id, nil))))
		await store.finish()
		edited = store.state.automationPreferences.clients[0]
		edited.allowsFocusedTab = true
		await store.send(.automation(.ui(.updateClient(edited))))
		await store.finish()
		#expect(store.state.automationPreferences.clients[0].followsPresets)
		#expect(store.state.automationPreferences.clients[0].allowsFocusedTab)
	}

	@Test
	internal func aClientsPresetMenuAppliesOnceOrFollowsSettings() async throws {
		let handMade = client(1, capabilities: [.read], policy: .alwaysAsk, scopes: [.profile(personal)])
		let store = store(clients: [handMade])
		expectNoDifference(AutomationClientPresetChoice(handMade, developerMode: false), .custom)

		await store.send(.automation(.ui(.clientPreset(handMade.id, .full))))
		await store.finish()
		var stored = store.state.automationPreferences.clients[0]
		#expect(!stored.followsPresets)
		expectNoDifference(stored.capabilities, Self.everything)
		expectNoDifference(stored.approvalPolicy, .never)
		expectNoDifference(AutomationClientPresetChoice(stored, developerMode: false), .preset(.full))

		// Applied once: the preset in Settings doesn't reach it.
		await store.send(.automation(.ui(.preset(.readOnly))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0], stored)

		await store.send(.automation(.ui(.clientPreset(handMade.id, nil))))
		await store.finish()
		stored = store.state.automationPreferences.clients[0]
		#expect(stored.followsPresets)
		expectNoDifference(stored.capabilities, Self.reading)
		expectNoDifference(AutomationClientPresetChoice(stored, developerMode: false), .fromSettings)
	}

	@Test
	internal func usePresetsForAllClientsMovesOutsideAgentsAndLeavesTheAssistants() async throws {
		let handMade = client(1, capabilities: Set(AutomationCapability.allCases), policy: .never, scopes: [.profile(personal)])
		let assistant = client(2, capabilities: Self.reading, policy: .alwaysAsk, scopes: [.profile(work)])
		let store = store(
			clients: [handMade, assistant],
			assistants: [.init(profileID: work, clientID: assistant.id)]
		)

		await store.send(.automation(.ui(.followPresets)))
		await store.finish()
		let clients = store.state.automationPreferences.clients
		#expect(clients[0].followsPresets)
		expectNoDifference(clients[0].capabilities, Self.acting)
		expectNoDifference(clients[0].approvalPolicy, .destructiveOnly)
		expectNoDifference(clients[1], assistant)
	}

	@Test
	internal func developerModeAddsAndRemovesTheDeveloperClassesOfFollowers() async throws {
		let handMade = client(1, capabilities: Self.everything, policy: .never, scopes: [.profile(personal)])
		let follower = client(2, following: true, scopes: [.profile(personal)])
		let store = store(clients: [handMade, follower], preset: .extensive)
		await store.send(.automation(.ui(.clientPreset(follower.id, nil))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[1].capabilities, Self.everything)

		await store.send(.settings(.developer(.ui(.developerModeEnabled(true)))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0], handMade)
		expectNoDifference(
			store.state.automationPreferences.clients[1].capabilities,
			Self.everything.union(Self.developer)
		)
		let granted = store.state.automationPreferences.clients[1].grantRevision

		await store.send(.settings(.developer(.ui(.developerModeEnabled(false)))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0], handMade)
		expectNoDifference(store.state.automationPreferences.clients[1].capabilities, Self.everything)
		#expect(store.state.automationPreferences.clients[1].grantRevision != granted)
	}

	@Test
	internal func settingsRowsShowAndSetTheProfilesPreset() async throws {
		var preferences = AutomationPreferences(preset: .extensive)
		preferences.setPresetOverride(.readOnly, for: work)
		var changes: [(Profile.ID, AutomationPreset?)] = []
		let presets = SettingsAgentPresets(preferences) { changes.append(($0, $1)) }
		expectNoDifference(presets.allProfiles, .extensive)
		expectNoDifference(presets.overrides, [work: .readOnly])

		presets.setOverride(personal, .full)
		presets.setOverride(work, nil)
		expectNoDifference(changes.map(\.0), [personal, work])
		expectNoDifference(changes.map(\.1), [.full, nil])
	}

	@Test
	internal func agentsCannotReachThePresetsThroughBrowserSettings() async throws {
		// Settings › Agents' presets and a profile's settings are the person's own rows.
		expectNoDifference(SettingsDestination.row(.agents, .agentPresets).access, .user)
		expectNoDifference(SettingsDestination.page(.profile).access, .user)

		// No preference an agent may set names them.
		for name in ["preset", "profilePresets", "followsPresets"] {
			#expect(AutomationPreferenceKey.protectedNames.contains(name))
			#expect(AutomationPreferenceKey(rawValue: name) == nil)
		}
		#expect(!AutomationPreferenceKey.allCases.contains { $0.rawValue.lowercased().contains("preset") })
		#expect(!AutomationSettingsRequest.Section.allCases.contains { $0.rawValue.lowercased().contains("preset") })
	}

	private func client(
		_ number: Int,
		following: Bool = false,
		capabilities: Set<AutomationCapability> = [],
		policy: AutomationApprovalPolicy = .alwaysAsk,
		scopes: [AutomationScope] = []
	) -> AutomationClient {
		let client = AutomationClient(
			id: UUID(100 + number),
			name: "Agent \(number)",
			credentialDigest: String(repeating: "a", count: 64),
			scopes: scopes,
			capabilities: capabilities,
			approvalPolicy: policy,
			grantRevision: UUID(200 + number),
			followsPresets: following
		)

		// A follower is stored holding what the default preset gives its scopes.
		return following && !scopes.isEmpty ? client.resolved(.standard) : client
	}

	private func store(
		clients: [AutomationClient],
		assistants: [AssistantAutomationClient] = [],
		preset: AutomationPreset = .standard,
		socket: Bool = false
	) -> TestStoreOf<AppFeature> {
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: clients, assistantClients: assistants, preset: preset)
		)
		if socket { state.automation.socketPath = "/tmp/arx-presets.sock" }
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
			$0.automationControl.credential = { .init(token: "fixture-token") }
		}
		store.exhaustivity = .off(showSkippedAssertions: false)
		return store
	}
}

extension AutomationClient {
	fileprivate func resolved(_ preset: AutomationPreset) -> Self {
		var client = self
		client.capabilities = preset.capabilities(developerMode: false)
		client.approvalPolicy = preset.approvalPolicy
		return client
	}
}
