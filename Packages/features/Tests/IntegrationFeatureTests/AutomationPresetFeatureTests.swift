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
@Suite(.dependencies, .timeLimit(.minutes(10)))
@MainActor
internal struct AutomationPresetFeatureTests {
	private static let reading: Set<AutomationCapability> = [.read, .screenshots, .pageContent]
	private static let acting: Set<AutomationCapability> = reading.union([.interact, .organize, .downloads, .signIn])
	private static let everything: Set<AutomationCapability> = acting.union([.history, .browserAdmin, .files, .saveFiles, .recording])
	private static let developer: Set<AutomationCapability> = [.devtools, .networkDetails, .script]

	private let personal: Profile.ID
	private let work: Profile.ID = .init(rawValue: UUID(90))
	private let workSpace: Space.ID = .init(rawValue: UUID(91))
	private let workTab: BrowserCore.Tab.ID = .init(rawValue: UUID(92))
	private let organization: BrowserOrganization

	/// The shared fixture's profile with its two spaces and two tabs, and a Work profile with a
	/// space and a tab of its own.
	internal init() {
		var organization = IntegrationFeatureTests().fixture()
		organization.profiles.append(.init(id: work, name: "Work"))
		organization.spaces.append(.init(id: workSpace, profileID: work, name: "Office", unpinnedTabs: [workTab]))
		organization.tabs.append(.init(
			id: workTab,
			profileID: work,
			restoration: .init(title: "Work page", url: URL(string: "https://capturecontext.dev/work")!)
		))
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

	/// A follower saved holding something other than what the presets give, as an earlier build
	/// stored the most careful preset, is put right by the next action, with no Settings edit.
	@Test
	internal func aFollowerSavedWithAnotherGrantIsPutRightAtTheNextAction() async throws {
		var stale = client(1, following: true, scopes: [.profile(personal), .profile(work)])
		stale.capabilities = Self.reading
		stale.approvalPolicy = .alwaysAsk
		let handMade = client(2, capabilities: [.read], policy: .alwaysAsk, scopes: [.profile(personal)])
		let store = store(clients: [stale, handMade], preset: .full)

		await store.send(.automation(.ui(.cancelNewClient)))
		await store.skipReceivedActions()
		await store.finish()
		expectNoDifference(store.state.automationPreferences.clients[0].capabilities, Self.everything)
		expectNoDifference(store.state.automationPreferences.clients[0].approvalPolicy, .never)
		#expect(store.state.automationPreferences.clients[0].grantRevision != stale.grantRevision)
		expectNoDifference(store.state.automationPreferences.clients[1], handMade)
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
	internal func eachProfilesPresetAppliesThereAtTheSameTime() async throws {
		let personalOnly = client(1, following: true, scopes: [.profile(personal)])
		let workOnly = client(2, following: true, scopes: [.profile(work)])
		let both = client(3, following: true, scopes: [.profile(personal), .profile(work)])
		let store = store(clients: [personalOnly, workOnly, both])
		let inPersonal = AutomationOperation.inspect(.init(targetID: organization.tabs[0].id.rawValue, expectedRevision: ""))
		let inWork = AutomationOperation.inspect(.init(targetID: workTab.rawValue, expectedRevision: ""))

		// Work gets wider than the rest.
		await store.send(.automation(.ui(.profilePreset(work, .full))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.profilePresets, [.init(profileID: work, preset: .full)])
		expectNoDifference(store.state.automationPreferences.clients[0], personalOnly)

		// The client in both stores the widest, and acts under each profile's own preset.
		expectNoDifference(store.state.automationPreferences.clients[2].capabilities, Self.everything)
		var seen = try #require(store.state.automationClient(both.id, for: inPersonal))
		expectNoDifference(seen.capabilities, Self.acting)
		expectNoDifference(seen.approvalPolicy, .destructiveOnly)
		seen = try #require(store.state.automationClient(both.id, for: inWork))
		expectNoDifference(seen.capabilities, Self.everything)
		expectNoDifference(seen.approvalPolicy, .never)

		// A wide preset in Work never reaches the client that is only in Personal.
		seen = try #require(store.state.automationClient(personalOnly.id, for: inPersonal))
		expectNoDifference(seen.capabilities, Self.acting)

		// Work gets more careful: Personal stays as it was for the same client.
		await store.send(.automation(.ui(.profilePreset(work, .readOnly))))
		await store.finish()
		seen = try #require(store.state.automationClient(both.id, for: inWork))
		expectNoDifference(seen.capabilities, Self.reading)
		expectNoDifference(seen.approvalPolicy, .alwaysAsk)
		seen = try #require(store.state.automationClient(both.id, for: inPersonal))
		expectNoDifference(seen.capabilities, Self.acting)
		expectNoDifference(seen.approvalPolicy, .destructiveOnly)

		// What names no profile gets the most careful of the two; what names both, too.
		seen = try #require(store.state.automationClient(both.id, for: .inventory(cursor: nil, limit: 10)))
		expectNoDifference(seen.capabilities, Self.reading)
		let move = AutomationOperation.command(.init(
			operationID: UUID(1),
			action: .moveTab,
			targetID: organization.tabs[0].id.rawValue,
			expectedRevision: String(repeating: "a", count: 64),
			destinationID: workSpace.rawValue,
			destinationRevision: String(repeating: "a", count: 64)
		))
		expectNoDifference(store.state.automationProfiles(of: move), [personal, work])
		seen = try #require(store.state.automationClient(both.id, for: move))
		expectNoDifference(seen.capabilities, Self.reading)

		// Same as all profiles again.
		await store.send(.automation(.ui(.profilePreset(work, nil))))
		await store.finish()
		expectNoDifference(store.state.automationPreferences.profilePresets, [])
		expectNoDifference(store.state.automationPreferences.clients.map(\.capabilities), [Self.acting, Self.acting, Self.acting])
	}

	@Test
	internal func aCallIsRefusedInOneProfileAndAllowedInAnotherInTheSameSession() async throws {
		let agent = client(1, following: true, scopes: [.profile(personal), .profile(work)]).resolved(.askFirst)
		let responses = LockIsolated<[AutomationResult]>([])
		let session = UUID(300)
		var state = state(clients: [agent], preset: .askFirst)
		state.automationPreferences.setPresetOverride(.readOnly, for: work)
		state.automation.sessions[session] = agent.id
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
			$0.automationControl.respond = { _, value in responses.withValue { $0.append(value) } }
		}

		// Organizing in Work, which is Read only: refused, naming the reason.
		let refused = try request(.createFolder, in: workSpace, agent: agent, session: session, store: store)
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		expectNoDifference(responses.value, [.failure(.deniedByProfile)])
		#expect(store.automation.pending[refused.id] == nil)
		#expect(store.workspace.folders.isEmpty)
		expectNoDifference(store.automation.activity.last?.outcome, "deniedByProfile Work")

		// The same call in Personal, which is Ask first: allowed, and it asks.
		let allowed = try request(.createFolder, in: organization.spaces[0].id, agent: agent, session: session, store: store)
		await store.send(.automation(.event(.host(.request(allowed))))).finish()
		expectNoDifference(responses.value, [.failure(.deniedByProfile)])
		expectNoDifference(store.automation.pending[allowed.id]?.awaitingApproval, true)

		// A class the agent's own grant lacks stays a plain denial.
		var plain = store.automationPreferences.clients[0]
		plain.capabilities = [.read]
		await store.send(.automation(.ui(.updateClient(plain)))).finish()
		responses.setValue([])
		let stored = store.automationPreferences.clients[0]
		let denied = try request(.createFolder, in: organization.spaces[0].id, agent: stored, session: session, store: store)
		await store.send(.automation(.event(.host(.request(denied))))).finish()
		expectNoDifference(responses.value.last, .failure(.denied))
	}

	@Test
	internal func aProfilesPresetCapsAGrantSetByHandAndItsPolicy() async throws {
		let agent = client(
			1,
			capabilities: Set(AutomationCapability.allCases),
			policy: .never,
			scopes: [.profile(personal), .profile(work)]
		)
		let responses = LockIsolated<[AutomationResult]>([])
		let session = UUID(300)
		var state = state(clients: [agent], preset: .full)
		state.automationPreferences.setPresetOverride(.askFirst, for: work)
		state.automation.sessions[session] = agent.id
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
			$0.automationControl.respond = { _, value in responses.withValue { $0.append(value) } }
		}

		// Its own "never ask" holds where the profile is Full.
		let free = try request(.createFolder, in: organization.spaces[0].id, agent: agent, session: session, store: store)
		await store.send(.automation(.event(.host(.request(free))))).finish()
		expectNoDifference(store.workspace.folders.map(\.name), ["Assistant folder"])

		// In Work, Ask first is the ceiling: the same grant asks.
		let asked = try request(.createFolder, in: workSpace, agent: agent, session: session, store: store)
		await store.send(.automation(.event(.host(.request(asked))))).finish()
		expectNoDifference(store.automation.pending[asked.id]?.awaitingApproval, true)
		expectNoDifference(store.workspace.folders.count, 1)

		// Lowering Work to Read only ends the request that was waiting under the old preset, so
		// approving it afterwards runs nothing.
		await store.send(.automation(.ui(.profilePreset(work, .readOnly)))).finish()
		expectNoDifference(responses.value.last, .failure(.denied))
		#expect(store.automation.pending[asked.id] == nil)
		await store.send(.automation(.ui(.approve(asked.id)))).finish()
		expectNoDifference(store.workspace.folders.count, 1)

		// Asked again, it is refused by the profile, and the stored grant is still what was set by hand.
		let stored = store.automationPreferences.clients[0]
		let refused = try request(.createFolder, in: workSpace, agent: stored, session: session, store: store)
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		expectNoDifference(responses.value.last, .failure(.deniedByProfile))
		expectNoDifference(store.workspace.folders.count, 1)
		expectNoDifference(stored.capabilities, agent.capabilities)
		expectNoDifference(stored.approvalPolicy, agent.approvalPolicy)
		#expect(!stored.followsPresets)
	}

	/// A profile's preset getting more careful ends what was approved under the old one, for a
	/// client whose stored grant doesn't change too: one that stays as wide elsewhere, and one
	/// whose grant was set by hand.
	@Test
	internal func aMoreCarefulProfileEndsWhatWasApprovedUnderTheOldPreset() async throws {
		let follower = client(1, following: true, scopes: [.profile(personal), .profile(work)]).resolved(.full)
		let handMade = client(2, capabilities: Self.everything, policy: .never, scopes: [.profile(work)])
		let elsewhere = client(3, capabilities: Self.everything, policy: .never, scopes: [.profile(personal)])
		let store = store(clients: [follower, handMade, elsewhere], preset: .full)

		await store.send(.automation(.ui(.profilePreset(work, .askFirst))))
		await store.receive(\.automation.event.presetGrantsChanged, [follower.id, handMade.id])
		await store.finish()
		let clients = store.state.automationPreferences.clients

		// Both keep their stored grant, and get a new revision: nothing bound to the old one runs.
		expectNoDifference(clients[0].capabilities, follower.capabilities)
		expectNoDifference(clients[0].approvalPolicy, .never)
		#expect(clients[0].grantRevision != follower.grantRevision)
		expectNoDifference(clients[1].capabilities, handMade.capabilities)
		#expect(clients[1].grantRevision != handMade.grantRevision)

		// The client that doesn't reach Work is left alone.
		expectNoDifference(clients[2], elsewhere)

		// Creating a profile names an existing one and is still app-wide: the careful one decides.
		let create = AutomationOperation.command(.init(
			operationID: UUID(1),
			action: .createProfile,
			targetID: personal.rawValue,
			expectedRevision: String(repeating: "a", count: 64),
			name: "New"
		))
		expectNoDifference(store.state.automationProfiles(of: create), [])
		let seen = try #require(store.state.automationClient(follower.id, for: create))
		#expect(!seen.capabilities.contains(.browserAdmin))
	}

	/// A client whose reply hasn't been released yet keeps its grant, since the host checks the
	/// stored client as it releases the reply; and a busy client isn't swept along when another
	/// one is reconciled.
	@Test
	internal func reconcilingWaitsForTheReplyAndLeavesBusyClientsAlone() throws {
		var first = client(1)
		first.reachesAllProfiles = true
		first.scopes = [.profile(personal), .profile(work)]
		var second = client(2)
		second.reachesAllProfiles = true
		second.scopes = [.profile(personal), .profile(work)]
		var state = state(clients: [first, second])
		let later = Profile.ID(rawValue: UUID(95))
		state.workspace.profiles.append(.init(id: later, name: "Later"))

		// The first one's reply is still on its way, as after the request that created the profile.
		state.automation.unreleasedReplies = [.init(requestID: UUID(700), clientID: first.id)]
		withDependencies {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		} operation: {
			_ = state.reconcileAgentProfiles()
			expectNoDifference(state.automationPreferences.clients[0], first)
			expectNoDifference(state.automationPreferences.clients[1].scopes.count, 3)

			// Once it is released, the first one gets the new profile too.
			state.automation.unreleasedReplies = []
			_ = state.reconcileAgentProfiles()
			expectNoDifference(state.automationPreferences.clients[0].scopes.count, 3)
			#expect(state.automationPreferences.clients[0].grantRevision != first.grantRevision)
		}
	}

	/// Use presets for all clients is judged against what each client held before: a hand-made
	/// Standard that keeps its stored grant but asks first in a profile now ends what was
	/// approved, its pass included.
	@Test
	internal func usePresetsForAllClientsEndsWhatANarrowerProfileNoLongerAllows() async throws {
		var handMade = client(1, capabilities: Self.acting, policy: .destructiveOnly, scopes: [.profile(personal), .profile(work)])
		handMade.mutationGrantUntil = Date(timeIntervalSince1970: 100 + 600)
		var state = state(clients: [handMade], preset: .askFirst)
		state.automationPreferences.setPresetOverride(.standard, for: work)
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.ui(.followPresets)))
		await store.finish()
		let stored = store.state.automationPreferences.clients[0]
		#expect(stored.followsPresets)
		expectNoDifference(stored.capabilities, Self.acting)
		expectNoDifference(stored.approvalPolicy, .destructiveOnly)
		#expect(stored.grantRevision != handMade.grantRevision)
		#expect(stored.mutationGrantUntil == nil)
	}

	/// The first launch after updating from a version where a follower held the most careful
	/// preset it reached: it keeps that, as its own, instead of gaining Full in Personal.
	@Test
	internal func theFirstLaunchAfterUpdatingGivesNoClientMoreThanBefore() async throws {
		let follower = client(1, following: true, scopes: [.profile(personal), .profile(work)]).resolved(.readOnly)
		var state = state(clients: [follower], preset: .full)
		state.automationPreferences.setPresetOverride(.readOnly, for: work)
		state.automationPreferences.presetsApplyPerProfile = false
		withDependencies {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		} operation: {
			_ = state.reconcileAgentProfiles()
		}
		let stored = state.automationPreferences.clients[0]
		#expect(state.automationPreferences.presetsApplyPerProfile)
		#expect(!stored.followsPresets)
		expectNoDifference(stored.capabilities, Self.reading)
		expectNoDifference(state.automationClient(stored, in: personal).capabilities, Self.reading)
	}

	/// The first launch after updating with developer mode on: the developer-mode reconcile, which
	/// rewrites followers, runs after the migration has compared what they were saved with.
	@Test
	internal func theFirstLaunchMigratesBeforeDeveloperModeRewritesFollowers() async throws {
		let follower = client(1, following: true, scopes: [.profile(personal), .profile(work)]).resolved(.readOnly)
		var state = state(clients: [follower], preset: .full)
		state.automationPreferences.setPresetOverride(.readOnly, for: work)
		state.automationPreferences.presetsApplyPerProfile = false
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.settings(.developer(.ui(.developerModeEnabled(true)))))
		await store.finish()
		let stored = store.state.automationPreferences.clients[0]
		#expect(!stored.followsPresets)
		expectNoDifference(stored.capabilities, Self.reading)
		expectNoDifference(store.state.automationClient(stored, in: personal).capabilities, Self.reading)
	}

	/// A 15-minute pass was given under the old presets: a profile it reached getting more
	/// careful ends it, as Stop does, and a change that leaves its profiles as they were doesn't.
	@Test
	internal func aMoreCarefulProfileEndsAFifteenMinutePass() async throws {
		let until = Date(timeIntervalSince1970: 100 + 600)
		var inWork = client(1, capabilities: Self.everything, policy: .alwaysAsk, scopes: [.profile(work)])
		inWork.mutationGrantUntil = until
		var inPersonal = client(2, capabilities: Self.everything, policy: .alwaysAsk, scopes: [.profile(personal)])
		inPersonal.mutationGrantUntil = until
		let store = store(clients: [inWork, inPersonal], preset: .full)

		await store.send(.automation(.ui(.profilePreset(work, .askFirst))))
		await store.receive(\.automation.event.presetGrantsChanged, [inWork.id])
		await store.finish()

		let clients = store.state.automationPreferences.clients
		#expect(clients[0].mutationGrantUntil == nil)
		expectNoDifference(clients[1].mutationGrantUntil, until)
	}

	/// A request is judged by the profile its target was in when it arrived, so a result for a
	/// tab it closed isn't refused as if it were app-wide; and a sign-in's status and cancel,
	/// which name no tab, belong to the handoff's profile.
	@Test
	internal func aRequestKeepsItsProfileAfterItsTargetIsGoneAndASignInFollowUpHasItsRecords() throws {
		let agent = client(1, following: true, scopes: [.profile(personal), .profile(work)]).resolved(.full)
		var state = state(clients: [agent], preset: .full)
		state.automationPreferences.setPresetOverride(.readOnly, for: work)
		let tab = organization.tabs[0]
		let close = AutomationRequest(
			id: UUID(400),
			clientID: agent.id,
			sessionID: UUID(300),
			operation: .command(.init(
				operationID: UUID(401),
				action: .closeTab,
				targetID: tab.id.rawValue,
				expectedRevision: String(repeating: "a", count: 64)
			))
		)
		state.bindAutomationProfiles(of: close)
		expectNoDifference(state.automationProfiles(of: close), [personal])

		// The tab is gone: still Personal's Full, not the careful grant of an app-wide call.
		state.workspace.tabs.remove(id: tab.id)
		expectNoDifference(state.automationProfiles(of: close.operation), [])
		expectNoDifference(state.automationProfiles(of: close), [personal])
		expectNoDifference(state.automationClient(for: close)?.capabilities, Self.everything)

		// A request that never arrived names nothing that exists, and is app-wide.
		var unbound = close
		unbound.id = UUID(402)
		expectNoDifference(state.automationClient(for: unbound)?.capabilities, Self.reading)

		// The same ID sent again with an app-wide operation is a new request: binding it as it
		// arrives drops Personal's, so the careful grant of every reached profile applies.
		var reused = close
		reused.operation = .inventory(cursor: nil, limit: 1)
		state.bindAutomationProfiles(of: reused)
		expectNoDifference(state.automationProfiles(of: reused), [])
		expectNoDifference(state.automationClient(for: reused)?.capabilities, Self.reading)
		#expect(!state.automation.requestProfiles.contains { $0.requestID == close.id })

		// Routing rewrites a pending request's operation under the same ID: its binding stays.
		state.workspace.tabs.append(tab)
		state.bindAutomationProfiles(of: close)
		state.workspace.tabs.remove(id: tab.id)
		var routed = close
		routed.operation = .inspect(.init(targetID: workTab.rawValue, expectedRevision: ""))
		expectNoDifference(state.automationProfiles(of: routed), [personal, work])

		// Sent once more as the close while its tab is there, it waits for approval: 70 later
		// requests don't evict its binding, and the tab can go again.
		state.workspace.tabs.append(tab)
		state.bindAutomationProfiles(of: close)
		state.workspace.tabs.remove(id: tab.id)
		state.automation.pending[close.id] = .init(request: close, grantRevision: agent.grantRevision)
		for number in 0 ..< 70 {
			var other = close
			other.id = UUID(500 + number)
			other.operation = .inspect(.init(targetID: workTab.rawValue, expectedRevision: ""))
			state.bindAutomationProfiles(of: other)
		}
		expectNoDifference(state.automation.requestProfiles.count, 64)
		expectNoDifference(state.automationProfiles(of: close), [personal])
		state.automation.pending[close.id] = nil

		// Sign-in begins on a Personal tab; its status names no tab and stays in Personal.
		let status = AutomationOperation.signIn(.init(operationID: UUID(410), action: .status))
		expectNoDifference(state.automationProfiles(of: status), [])
		state.automation.signIn.records[UUID(410)] = .init(
			request: .init(operationID: UUID(410), action: .begin, targetID: organization.tabs[1].id.rawValue),
			clientID: agent.id,
			sessionID: UUID(300),
			grantRevision: agent.grantRevision,
			profileID: personal,
			tabID: organization.tabs[1].id,
			nativePageID: 1,
			documentRevision: 1,
			sessionRevision: 1,
			status: .approvalRequired,
			expiresAt: Date(timeIntervalSince1970: 1_000)
		)
		expectNoDifference(state.automationProfiles(of: status), [personal])
		#expect(try #require(state.automationClient(agent.id, for: status)).allowsSignIn)
	}

	@Test
	internal func allProfilesIsOneClickAndIncludesAProfileCreatedLater() async throws {
		let agent = client(1, following: true)
		let other = client(2, following: true, scopes: [.profile(personal)])
		let store = store(clients: [agent, other], preset: .full)

		// Nothing reaches a profile until the person clicks.
		expectNoDifference(store.state.automationPreferences.clients[0].scopes, [])
		expectNoDifference(store.state.automationPreferences.clients[0].capabilities, [])

		await store.send(.automation(.ui(.clientAllProfiles(agent.id, true))))
		await store.finish()
		var stored = store.state.automationPreferences.clients[0]
		#expect(stored.reachesAllProfiles)
		expectNoDifference(stored.scopes, [.profile(personal), .profile(work)])
		expectNoDifference(stored.capabilities, Self.everything)
		expectNoDifference(stored.approvalPolicy, .never)

		// An edited copy can't take the switch off, nor put it on for another client.
		var copy = stored
		copy.reachesAllProfiles = false
		await store.send(.automation(.ui(.updateClient(copy))))
		var forged = store.state.automationPreferences.clients[1]
		forged.reachesAllProfiles = true
		await store.send(.automation(.ui(.updateClient(forged))))
		await store.finish()
		#expect(store.state.automationPreferences.clients[0].reachesAllProfiles)
		#expect(!store.state.automationPreferences.clients[1].reachesAllProfiles)

		// A profile created later is one of them, for that client only.
		let later = Profile.ID(rawValue: UUID(95))
		var changed = store.state.workspace
		changed.profiles.append(.init(id: later, name: "Later"))
		await store.send(.main(.reconcile(changed)))
		await store.send(.main(.delegate(.organizationChanged(changed))))
		await store.skipReceivedActions()
		await store.finish()
		stored = store.state.automationPreferences.clients[0]
		expectNoDifference(stored.scopes, [.profile(personal), .profile(work), .profile(later)])
		expectNoDifference(store.state.automationPreferences.clients[1].scopes, [.profile(personal)])

		// While the client has a request in flight, a new profile waits: the request that created
		// it isn't refused by its own new scope.
		let latest = Profile.ID(rawValue: UUID(96))
		var pendingState = store.state
		pendingState.workspace.profiles.append(.init(id: latest, name: "Latest"))
		let waiting = AutomationRequest(id: UUID(700), clientID: agent.id, sessionID: UUID(701), operation: .inventory(cursor: nil, limit: 1))
		pendingState.automation.pending[waiting.id] = .init(request: waiting, grantRevision: stored.grantRevision)
		withDependencies {
			$0.uuid = .incrementing
		} operation: {
			_ = pendingState.reconcileAgentProfiles()
			expectNoDifference(pendingState.automationPreferences.clients[0].scopes.count, 3)
			pendingState.automation.pending[waiting.id] = nil
			_ = pendingState.reconcileAgentProfiles()
			expectNoDifference(pendingState.automationPreferences.clients[0].scopes.count, 4)
		}

		// Turning it off keeps the profiles it had and stops adding new ones.
		await store.send(.automation(.ui(.clientAllProfiles(agent.id, false))))
		await store.finish()
		stored = store.state.automationPreferences.clients[0]
		#expect(!stored.reachesAllProfiles)
		expectNoDifference(stored.scopes.count, 3)
	}

	/// Every check of a request reads its client through the resolver, never a stored one.
	@Test
	internal func noRequestCheckReadsAStoredClient() throws {
		let sources = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appending(path: "Sources/AppFeature")
		let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "swift" && !$0.lastPathComponent.contains("Smoke") }
		#expect(files.count > 50)

		// Looked up by a request's client anywhere but in the resolver.
		let byRequest = /clients\.first(\(where:)? ?\{ \$0\.id == (pending\.)?request\.clientID/
		// The files that validate or run requests hold no stored lookup at all.
		let any = /[cC]lients\.first(Index)?(\(where:)? ?\{ \$0\.id ==/
		let reads: Set<String> = [
			// The resolver itself.
			"AutomationProfileGrants.swift",
			// Settings edits of the stored grant, and the reducer's own handlers for them.
			"BrowserAutomation.swift", "AutomationPresets.swift", "AutomationPresetsView.swift",
			"AutomationSettingsView.swift", "AppChats.swift", "HeadlessRun.swift",
			// Names and scopes only: no class or policy is read.
			"AutomationPresence.swift", "AutomationPresentation.swift", "AutomationRouting.swift",
			"AutomationSignInView.swift", "AutomationPersonView.swift",
			// Whether the agent was stopped, which ends its handoff or question (DEV-1467).
			"AutomationPerson.swift",
			// Reads the stored client to cap it in the sign-in's own profile.
			"AutomationSignIn.swift",
		]
		for file in files {
			let text = try String(contentsOf: file, encoding: .utf8)
			let name = file.lastPathComponent
			if name != "AutomationProfileGrants.swift" {
				#expect(text.firstMatch(of: byRequest) == nil, "\(name) reads a request's stored client")
			}
			if !reads.contains(name), name.hasPrefix("Automation") {
				#expect(text.firstMatch(of: any) == nil, "\(name) reads a stored client")
			}
		}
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
		// Settings › MCP's presets and a profile's settings are the person's own rows.
		expectNoDifference(SettingsDestination.row(.agents, .agentPresets).access, .user)
		expectNoDifference(SettingsDestination.page(.profile).access, .user)

		// No preference an agent may set names them.
		for name in ["preset", "profilePresets", "followsPresets", "reachesAllProfiles"] {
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

	/// A mutating command on a space, with the revision the client's inventory gives it.
	private func request(
		_ action: AutomationCommand.Action,
		in space: Space.ID,
		agent: AutomationClient,
		session: UUID,
		store: StoreOf<AppFeature>
	) throws -> AutomationRequest {
		let items = AutomationInventoryBuilder.items(client: agent, organization: store.workspace, snapshots: [:])
		let item = try #require(items.first { $0.id == space.rawValue })
		return .init(
			id: UUID(),
			clientID: agent.id,
			sessionID: session,
			operation: .command(.init(
				operationID: UUID(),
				action: action,
				targetID: item.id,
				expectedRevision: item.revision,
				name: "Assistant folder"
			))
		)
	}

	private func state(
		clients: [AutomationClient],
		assistants: [AssistantAutomationClient] = [],
		preset: AutomationPreset = .standard
	) -> AppFeature.State {
		.init(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: clients, assistantClients: assistants, preset: preset)
		)
	}

	private func store(
		clients: [AutomationClient],
		assistants: [AssistantAutomationClient] = [],
		preset: AutomationPreset = .standard,
		socket: Bool = false
	) -> TestStoreOf<AppFeature> {
		var state = state(clients: clients, assistants: assistants, preset: preset)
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
