@testable import AppFeature
import AgentClient
import BrowserCore
import ChatFeature
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

/// Refusals that say why, show to the person and can be allowed where they are (DEV-1459). A
/// client given everything by hand reaches Personal, which has no preset of its own, and Work,
/// whose preset is Read only.
@Suite(.dependencies, .timeLimit(.minutes(10)))
@MainActor
internal struct AutomationDenialTests {
	private let personalProfile: Profile.ID
	private let personalSpace: Space.ID
	private let personalTab: BrowserCore.Tab.ID
	private let work: Profile.ID = .init(rawValue: UUID(90))
	private let workSpace: Space.ID = .init(rawValue: UUID(91))
	private let workTab: BrowserCore.Tab.ID = .init(rawValue: UUID(92))
	private let organization: BrowserOrganization
	private let session: UUID = UUID(300)
	private let start: Date = Date(timeIntervalSince1970: 100)

	internal init() {
		var organization = IntegrationFeatureTests().fixture()
		organization.profiles.append(.init(id: work, name: "Work"))
		organization.spaces.append(.init(id: workSpace, profileID: work, name: "Office", unpinnedTabs: [workTab]))
		organization.tabs.append(.init(
			id: workTab,
			profileID: work,
			restoration: .init(title: "Tripo", url: URL(string: "https://www.tripo3d.ai/login?next=%2Fhome")!)
		))
		self.organization = organization
		let space = organization.spaces[0]
		self.personalProfile = space.profileID
		self.personalSpace = space.id
		self.personalTab = space.unpinnedTabs[0]
	}

	// MARK: - Reasons

	@Test
	internal func aPresetRefusalNamesThePresetTheProfileTheClassAndTheSite() {
		let state = state()
		let request = request(.click(click(on: workTab)))

		expectNoDifference(validation(request, in: state), .deniedByProfile)
		expectNoDifference(
			state.automationDenialReason(request),
			.init(
				source: .profilePreset,
				missing: [.interact],
				preset: .readOnly,
				profiles: ["Work"],
				profileID: work,
				site: "https://www.tripo3d.ai"
			)
		)
	}

	@Test
	internal func aRefusalByTheClientsOwnAccessNamesTheMissingClasses() {
		let state = state(capabilities: [.read, .pageContent])
		let request = request(.click(click(on: personalTab)))

		expectNoDifference(validation(request, in: state), .denied)
		let reason = state.automationDenialReason(request)
		expectNoDifference(reason.source, .clientGrant)
		expectNoDifference(reason.missing, [.interact])
		expectNoDifference(reason.profileID, personalProfile)

		// A grant set by hand follows no preset, so none is named.
		expectNoDifference(reason.preset, nil)
		#expect(reason.message.contains("page interaction"))
	}

	@Test
	internal func aClientThatFollowsThePresetsHearsWhichPresetLeavesTheClassOut() {
		var state = state(capabilities: AutomationPreset.readOnly.capabilities(developerMode: false))
		state.automationPreferences.clients[0].followsPresets = true
		state.automationPreferences.preset = .readOnly
		state.automationPreferences.setPresetOverride(nil, for: work)

		let reason = state.automationDenialReason(request(.click(click(on: personalTab))))
		expectNoDifference(reason.source, .clientGrant)
		expectNoDifference(reason.preset, .readOnly)
	}

	@Test
	internal func aCallOutsideTheClientsReachSaysSoAndOffersNothingToAllow() {
		var state = state()
		state.automationPreferences.clients[0].scopes = [.profile(personalProfile)]
		let request = request(.inspect(.init(targetID: workTab.rawValue, expectedRevision: Self.revision)))

		let reason = state.automationDenialReason(request)
		expectNoDifference(reason.source, .outOfReach)
		expectNoDifference(reason.missing, [])
		#expect(!reason.isAllowable)
	}

	// MARK: - Inline allow

	@Test
	internal func theRefusalReachesTheAgentAndThePageAndAllowOnceLiftsItOnThatSiteForFiveMinutes() async throws {
		let replies = LockIsolated<[AutomationDenial]>([])
		let plain = LockIsolated<[AutomationResult]>([])
		let store = Store(initialState: state()) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
			$0.automationControl.respond = { _, result in plain.withValue { $0.append(result) } }
			$0.automationControl.respondDenied = { _, _, denial in replies.withValue { $0.append(denial) } }
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()

		// The agent hears why, and the person sees it on the page, without anything waiting on them.
		expectNoDifference(replies.value.map(\.source), [.profilePreset])
		expectNoDifference(plain.value, [])
		let note = try #require(store.state.agentDenial(on: workTab, at: start))
		expectNoDifference(note.id, refused.id)
		#expect(note.canAllow && note.canAllowOnSite)
		#expect(store.automation.pending.isEmpty)

		await store.send(.automation(.ui(.denialAnswered(refused.id, .allowOnce)))).finish()
		expectNoDifference(
			store.automationPreferences.allowances,
			[.init(
				clientID: UUID(101),
				profileID: work,
				origin: "https://www.tripo3d.ai",
				capabilities: [.interact],
				expiresAt: start.addingTimeInterval(300)
			)]
		)
		#expect(store.state.agentDenial(on: workTab, at: start) == nil)

		// The same click passes the check now; a click on another site in Work doesn't.
		let retried = request(.click(click(on: workTab)))
		#expect(validation(retried, in: store.state) != .deniedByProfile)
		var elsewhere = store.state
		elsewhere.workspace.tabs[id: workTab]?.restoration.url = URL(string: "https://example.com/")!
		expectNoDifference(validation(retried, in: elsewhere), .deniedByProfile)

		// Five minutes later it is refused again.
		expectNoDifference(validation(retried, in: store.state, at: start.addingTimeInterval(301)), .deniedByProfile)
	}

	@Test
	internal func allowOnTheSiteLastsAndIsRemovedFromSettings() async throws {
		let store = Store(initialState: state()) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		await store.send(.automation(.ui(.denialAnswered(refused.id, .allowOnSite)))).finish()

		let allowance = try #require(store.automationPreferences.allowances.first)
		expectNoDifference(allowance.expiresAt, nil)
		expectNoDifference(allowance.origin, "https://www.tripo3d.ai")

		// The tool list shows what it allows; a day later it still holds.
		#expect(store.automationPreferences.grantSummary(for: store.automationPreferences.clients[0]).contains([.interact]))
		#expect(validation(request(.click(click(on: workTab))), in: store.state, at: start.addingTimeInterval(86_400)) != .deniedByProfile)

		await store.send(.automation(.ui(.removeAllowance(allowance)))).finish()
		expectNoDifference(store.automationPreferences.allowances, [])
		expectNoDifference(validation(request(.click(click(on: workTab))), in: store.state), .deniedByProfile)
	}

	@Test
	internal func revokingTheClientRemovesWhatWasAllowed() async throws {
		let store = Store(initialState: state()) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		await store.send(.automation(.ui(.denialAnswered(refused.id, .allowOnSite)))).finish()
		#expect(!store.automationPreferences.allowances.isEmpty)

		await store.send(.automation(.ui(.revokeClient(UUID(101))))).finish()
		expectNoDifference(store.automationPreferences.allowances, [])
	}

	@Test
	internal func dismissingAllowsNothing() async throws {
		let store = Store(initialState: state()) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		await store.send(.automation(.ui(.denialAnswered(refused.id, .dismiss)))).finish()

		expectNoDifference(store.automationPreferences.allowances, [])
		expectNoDifference(store.automation.denials, [])
	}

	@Test
	internal func aRuleNoAllowanceLiftsCanNotBeAllowed() async throws {
		var state = state()
		state.automationPreferences.clients[0].scopes = [.profile(personalProfile)]
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.inspect(.init(targetID: workTab.rawValue, expectedRevision: Self.revision)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		await store.send(.automation(.ui(.denialAnswered(refused.id, .allowOnSite)))).finish()

		expectNoDifference(store.automationPreferences.allowances, [])
	}

	@Test
	internal func anAssistantsRefusalShowsInItsChatAndAllowingThereLiftsIt() async throws {
		var state = state()
		state.automationPreferences.assistantClients = [.init(profileID: work, clientID: UUID(101))]
		state.chats.append(ChatFeature.State(id: work, isLoaded: true))
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()

		// The chat says it; the page doesn't, since the assistant's own chat is where the person is.
		let note = try #require(store.chats[id: work]?.denials.first)
		expectNoDifference(note.id, refused.id)
		expectNoDifference(note.denial.source, .profilePreset)
		#expect(note.canAllow)
		#expect(store.state.agentDenial(on: workTab, at: start) == nil)

		await store.send(.chats(.element(id: work, action: .ui(.denialAnswered(refused.id, .allowOnSite))))).finish()
		expectNoDifference(store.chats[id: work]?.denials, [])
		expectNoDifference(store.automationPreferences.allowances.map(\.origin), ["https://www.tripo3d.ai"])
		#expect(validation(request(.click(click(on: workTab))), in: store.state) != .deniedByProfile)
	}

	// MARK: - Telling the agent (DEV-1475)

	@Test
	internal func allowingARefusalTellsThatClientAloneInItsEvents() async throws {
		var initial = state()
		var bystander = initial.automationPreferences.clients[0]
		bystander.id = UUID(102)
		bystander.grantRevision = UUID(202)
		initial.automationPreferences.clients.append(bystander)
		let store = Store(initialState: initial) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		await store.send(.automation(.ui(.denialAnswered(refused.id, .allowOnce)))).finish()

		let expected = AutomationGrantNotice(
			sequence: 1,
			clientID: UUID(101),
			capabilities: [.interact],
			scope: .site,
			site: "https://www.tripo3d.ai",
			profileID: work,
			expiresAt: start.addingTimeInterval(300),
			refusedRequestID: refused.id,
			time: start
		)
		let client = store.automationPreferences.clients[0]
		expectNoDifference(store.state.automationChanges(for: client, snapshots: { _ in nil })?.grants, [expected])
		expectNoDifference(store.state.automationChanges(for: store.automationPreferences.clients[1], snapshots: { _ in nil })?.grants, [])

		// Profiles are sandboxes: once the client no longer reaches Work, it isn't told of Work's grant.
		var narrowed = client
		narrowed.scopes = [.profile(personalProfile)]
		expectNoDifference(store.state.automationGrantNotices(for: narrowed), [])

		// The helper turns it into one accessGranted event, after the subscription began.
		let events = AutomationEvent.grants([expected], after: 0, firstSequence: 7, time: start)
		expectNoDifference(events.map(\.kind), [.accessGranted])
		expectNoDifference(events.first?.grant?.refusedRequestID, refused.id)
		expectNoDifference(AutomationEvent.grants([expected], after: 1, firstSequence: 7, time: start), [])
	}

	@Test
	internal func widenedAccessInSettingsIsNotedForTheClient() async throws {
		let store = Store(initialState: state(capabilities: [.read, .pageContent])) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		var client = store.automationPreferences.clients[0]
		client.capabilities.insert(.interact)
		await store.send(.automation(.ui(.updateClient(client)))).finish()

		let notices = store.automation.grantNotices
		#expect(!notices.isEmpty)
		#expect(notices.allSatisfy { $0.clientID == UUID(101) && $0.refusedRequestID == nil })
		// Personal has no preset of its own and gains interaction; Work's Read only preset keeps it out.
		#expect(notices.contains { $0.profileID == personalProfile && $0.capabilities.contains(.interact) })
		#expect(!notices.contains { $0.profileID == work && $0.capabilities.contains(.interact) })

		// Taking it away again notes nothing.
		let before = notices.count
		client = store.automationPreferences.clients[0]
		client.capabilities.remove(.interact)
		await store.send(.automation(.ui(.updateClient(client)))).finish()
		expectNoDifference(store.automation.grantNotices.count, before)
	}

	@Test
	internal func theAssistantRefusedMidTurnIsToldWhenItsTurnEnds() async throws {
		var state = state()
		state.automationPreferences.assistantClients = [.init(profileID: work, clientID: UUID(101))]
		let conversationID = AgentConversation.ID(rawValue: UUID(500))
		var chat = ChatFeature.State(id: work, isLoaded: true)
		chat.conversations = [.init(
			id: conversationID,
			profileID: work,
			provider: .claude,
			title: "Tripo",
			createdAt: start,
			updatedAt: start
		)]
		chat.turns[conversationID] = .init(prompt: "Make a model", attachments: [], promptID: UUID(501), replyID: UUID(502))
		state.chats.append(chat)
		let store = Store(initialState: state) { AppFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.date.now = start
		}
		let refused = request(.click(click(on: workTab)))
		await store.send(.automation(.event(.host(.request(refused))))).finish()
		expectNoDifference(store.chats[id: work]?.refusedIn[refused.id], conversationID)

		// Allowed while the turn still runs: kept for when it ends, never dropped.
		await store.send(.chats(.element(id: work, action: .ui(.denialAnswered(refused.id, .allowOnce))))).finish()
		let grant = try #require(store.chats[id: work]?.pendingGrants[conversationID]?.first)
		expectNoDifference(grant.id, refused.id)
		#expect(grant.agentText.contains("page interaction"))
		#expect(grant.agentText.contains("www.tripo3d.ai"))
		#expect(grant.agentText.contains("fresh operationID"))
		#expect(!grant.note.isEmpty)
	}

	// MARK: - Helpers

	private static let revision: String = String(repeating: "a", count: 64)

	private func click(on tab: BrowserCore.Tab.ID) -> AutomationClickRequest {
		.init(operationID: UUID(), targetID: tab.rawValue, expectedRevision: Self.revision, snapshotID: "s", reference: "r")
	}

	private func request(_ operation: AutomationOperation) -> AutomationRequest {
		.init(id: UUID(), clientID: UUID(101), sessionID: session, operation: operation)
	}

	private func state(
		capabilities: Set<AutomationCapability> = Set(AutomationCapability.allCases)
	) -> AppFeature.State {
		let client = AutomationClient(
			id: UUID(101),
			name: "Agent",
			credentialDigest: String(repeating: "a", count: 64),
			scopes: [.profile(personalProfile), .profile(work)],
			capabilities: capabilities,
			approvalPolicy: .never,
			grantRevision: UUID(201)
		)
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: [client], preset: .full)
		)
		state.automationPreferences.setPresetOverride(.readOnly, for: work)
		state.automation.sessions[session] = client.id
		return state
	}

	/// The check a request meets as it arrives, at `date` (allowances end by the clock).
	private func validation(
		_ request: AutomationRequest,
		in state: AppFeature.State,
		at date: Date? = nil
	) -> AutomationFailure? {
		let date = date ?? start
		return withDependencies { $0.date.now = date } operation: {
			state.automationValidation(
				.init(request: request, grantRevision: UUID(201)),
				snapshots: [:],
				now: date
			)
		}
	}
}
