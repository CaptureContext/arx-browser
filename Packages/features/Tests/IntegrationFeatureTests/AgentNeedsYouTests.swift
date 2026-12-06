@testable import AppFeature
import AppUI
import BrowserAutomationClient
import BrowserCore
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1464: a waiting approval shows where the person is, queues oldest first, and says itself
/// louder only while Arx is behind.
extension IntegrationFeatureTests {
	@Test
	internal func waitingApprovalsQueueOldestFirstAndMarkTheirTab() async throws {
		let state = needsYouFixture()
		let first = needsYouRequest(id: UUID(84), operationID: UUID(83), try needsYouCloseTab(state: state))
		// Arx runs one change at a time and answers another `busy`; a batch waits beside it.
		let second = needsYouBatch(id: UUID(86), try needsYouCreateFolder(state: state))
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.respond = { _, _ in }
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.request(first)))))
		await store.receive(\.automation.event.inspected)
		await store.send(.automation(.event(.host(.request(second)))))
		await store.receive(\.automation.event.inspected)
		await store.finish()

		// Arrival order, not the dictionary's.
		expectNoDifference(store.state.automation.approvalQueue.map(\.request.id), [first.id, second.id])

		// The closing tab's row shows the hand; the folder request names a space and marks nothing.
		let tabID = state.workspace.tabs[0].id
		#expect(store.state.main.sidebar.tabAgents[tabID]?.needsYou == true)
		expectNoDifference(store.state.main.sidebar.tabAgents.values.filter(\.needsYou).count, 1)

		// Answered, the oldest leaves and the next is in front.
		await store.send(.automation(.ui(.decline(first.id))))
		await store.finish()
		expectNoDifference(store.state.automation.approvalQueue.map(\.request.id), [second.id])
		#expect(store.state.main.sidebar.tabAgents[tabID]?.needsYou != true)
	}

	@Test
	internal func waitingApprovalInSightSaysNothingMore() async throws {
		// Arx in front: the card is in the front window. The client's test value fails any call.
		var state = needsYouFixture()
		state.windowIsOpen = true
		state.focusedWindowID = state.main.id
		let request = needsYouRequest(id: UUID(84), operationID: UUID(83), try needsYouCloseTab(state: state))
		let clock = TestClock()
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.respond = { _, _ in }
			$0.continuousClock = clock
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.receive(\.automation.event.inspected)
		await clock.advance(by: .seconds(600))
		await store.finish()

		#expect(store.state.automation.pending[request.id]?.waitsForApproval == true)
		#expect(store.state.automation.needsYou.notified.isEmpty)
		#expect(!store.state.automation.needsYou.requestsAttention)
	}

	@Test
	internal func waitingApprovalInAnotherWindowLeavesThatWindowInFront() async throws {
		// Arx in front, the person in another window: the card shows there, and the main window
		// isn't brought over it as it was before DEV-1464.
		var state = needsYouFixture()
		let other = UUID(90)
		state.windowIsOpen = true
		state.focusedWindowID = other
		let request = needsYouRequest(id: UUID(84), operationID: UUID(83), try needsYouCloseTab(state: state))
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.respond = { _, _ in }
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.receive(\.automation.event.inspected)
		await store.finish()

		#expect(store.state.automation.pending[request.id]?.waitsForApproval == true)
		expectNoDifference(store.state.focusedWindowID, other)
		#expect(store.state.automation.needsYou.notified.isEmpty)
	}

	@Test
	internal func waitingApprovalBehindArxNotifiesBouncesAndRemindsOnce() async throws {
		var state = needsYouFixture()
		state.windowIsOpen = true
		state.media.automaticEntry.isApplicationActive = false
		let request = needsYouRequest(id: UUID(84), operationID: UUID(83), try needsYouCloseTab(state: state))
		let calls = LockIsolated<[String]>([])
		let notices = LockIsolated<[AgentNeedsYouNotice]>([])
		let clock = TestClock()
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.respond = { _, _ in }
			$0.continuousClock = clock
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
			$0.agentNeedsYou = .init(
				notify: { notice in
					notices.withValue { $0.append(notice) }
					calls.withValue { $0.append("notify") }
				},
				withdraw: { ids in calls.withValue { $0.append("withdraw \(ids.joined())") } },
				requestAttention: { calls.withValue { $0.append("attention") } },
				cancelAttention: { calls.withValue { $0.append("cancelAttention") } }
			)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.receive(\.automation.event.inspected)
		await Task.megaYield()
		expectNoDifference(calls.value, ["attention", "notify"])
		let identifier = AgentNeedsYou.notificationIdentifier(request.id)
		expectNoDifference(notices.value.first?.identifier, identifier)
		expectNoDifference(notices.value.first?.title, String.localized(.appUI.automation.needsYouTitle("Fixture client")))
		expectNoDifference(notices.value.first?.subtitle, state.workspace.tabs[0].displayTitle)

		// One reminder after three minutes, and no more.
		await clock.advance(by: .seconds(179))
		expectNoDifference(calls.value.count, 2)
		await clock.advance(by: .seconds(1))
		await Task.megaYield()
		expectNoDifference(calls.value, ["attention", "notify", "attention", "notify"])
		#expect(notices.value.last?.body.isEmpty == false)
		#expect(notices.value.last?.body != notices.value.first?.body)
		await clock.advance(by: .seconds(600))
		expectNoDifference(calls.value.count, 4)

		// Answered: the notification goes, and so does the Dock bounce.
		await store.send(.automation(.ui(.decline(request.id))))
		await store.finish()
		expectNoDifference(calls.value.suffix(2).sorted(), ["cancelAttention", "withdraw \(identifier)"])
		#expect(store.state.automation.approvalQueue.isEmpty)
		#expect(store.state.automation.needsYou.notified.isEmpty)
		#expect(!store.state.automation.needsYou.requestsAttention)
	}

	@Test
	internal func comingBackToArxTakesBackTheNotificationAndTheReminder() async throws {
		var state = needsYouFixture()
		state.windowIsOpen = true
		state.media.automaticEntry.isApplicationActive = false
		let request = needsYouRequest(id: UUID(84), operationID: UUID(83), try needsYouCloseTab(state: state))
		let calls = LockIsolated<[String]>([])
		let clock = TestClock()
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.respond = { _, _ in }
			$0.continuousClock = clock
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
			$0.agentNeedsYou = .init(
				notify: { _ in calls.withValue { $0.append("notify") } },
				withdraw: { _ in calls.withValue { $0.append("withdraw") } },
				requestAttention: { calls.withValue { $0.append("attention") } },
				cancelAttention: { calls.withValue { $0.append("cancelAttention") } }
			)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.request(request)))))
		await store.receive(\.automation.event.inspected)
		await Task.megaYield()
		expectNoDifference(calls.value, ["attention", "notify"])

		// The card is in sight again: the notification goes, and the reminder never comes.
		await store.send(.media(.event(.applicationActivityChanged(isActive: true))))
		await Task.megaYield()
		expectNoDifference(calls.value.suffix(2).sorted(), ["cancelAttention", "withdraw"])
		await clock.advance(by: .seconds(600))
		expectNoDifference(calls.value.count, 4)

		// Still waiting, it stays on the card in every window.
		#expect(store.state.automation.pending[request.id]?.waitsForApproval == true)
		#expect(store.state.automation.needsYou.notified.isEmpty)

		// Looked away again from a card they saw: only the reminder, three minutes on.
		await store.send(.media(.event(.applicationActivityChanged(isActive: false))))
		await clock.advance(by: .seconds(180))
		await Task.megaYield()
		expectNoDifference(Array(calls.value.dropFirst(4)), ["attention", "notify"])

		await store.send(.automation(.ui(.decline(request.id))))
		await store.finish()
	}

	@Test
	internal func approvedAnywhereLeavesEveryWindowAndTheSidebar() async throws {
		var state = needsYouFixture()
		state.windowIsOpen = true
		let request = needsYouBatch(id: UUID(84), try needsYouCreateFolder(state: state))
		let closing = needsYouRequest(id: UUID(86), operationID: UUID(85), try needsYouCloseTab(state: state))
		let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
			$0.automationControl.respond = { _, _ in }
			$0.uuid = .incrementing
			$0.date.now = Date(timeIntervalSince1970: 100)
		}
		store.exhaustivity = .off(showSkippedAssertions: false)

		await store.send(.automation(.event(.host(.request(closing)))))
		await store.receive(\.automation.event.inspected)
		await store.send(.automation(.event(.host(.request(request)))))
		await store.receive(\.automation.event.inspected)
		expectNoDifference(store.state.automation.approvalQueue.count, 2)

		// Every window reads the one queue, so an answer in any of them clears it for all.
		await store.send(.automation(.ui(.approve(closing.id))))
		await store.send(.automation(.ui(.approve(request.id))))
		await store.finish()
		#expect(store.state.automation.approvalQueue.isEmpty)
		#expect(store.state.automation.needsYou.order.isEmpty)
		let marked = store.state.main.sidebar.tabAgents.values.filter(\.needsYou)
		#expect(marked.isEmpty)
		let waitingTabs = store.state.main.agents.flatMap(\.tabs).filter(\.needsYou)
		#expect(waitingTabs.isEmpty)
	}

	// MARK: - Fixture

	private func needsYouFixture() -> AppFeature.State {
		let organization = fixture()
		let client = AutomationClient(
			id: UUID(80),
			name: "Fixture client",
			credentialDigest: String(repeating: "0", count: 64),
			scopes: [
				.space(organization.spaces[0].id, profileID: organization.profiles[0].id),
			],
			allowsRead: true,
			allowsManagement: true,
			grantRevision: UUID(82)
		)
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: [client])
		)
		state.automation.sessions[UUID(81)] = client.id
		state.automation.sessions[UUID(87)] = client.id
		return state
	}

	private func needsYouItems(state: AppFeature.State) -> [AutomationInventoryItem] {
		AutomationInventoryBuilder.items(
			client: state.automationPreferences.clients[0],
			organization: state.workspace,
			snapshots: [:]
		)
	}

	private func needsYouCloseTab(state: AppFeature.State) throws -> AutomationCommand {
		let tabID = state.workspace.tabs[0].id.rawValue
		let item = try #require(needsYouItems(state: state).first { $0.id == tabID })
		return .init(operationID: UUID(83), action: .closeTab, targetID: item.id, expectedRevision: item.revision)
	}

	private func needsYouCreateFolder(state: AppFeature.State) throws -> AutomationCommand {
		let item = try #require(needsYouItems(state: state).first)
		return .init(
			operationID: UUID(85),
			action: .createFolder,
			targetID: item.id,
			expectedRevision: item.revision,
			name: "Assistant folder"
		)
	}

	private func needsYouBatch(
		id: UUID,
		_ command: AutomationCommand
	) -> AutomationRequest {
		let plan = AutomationBatchPlan(batchID: UUID(88), steps: [.command(command)])
		return .init(id: id, clientID: UUID(80), sessionID: UUID(87), operation: .batch(plan))
	}

	private func needsYouRequest(
		id: UUID,
		operationID: UUID,
		sessionID: UUID = UUID(81),
		_ command: AutomationCommand
	) -> AutomationRequest {
		var command = command
		command.operationID = operationID
		return .init(id: id, clientID: UUID(80), sessionID: sessionID, operation: .command(command))
	}
}
