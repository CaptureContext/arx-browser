import BrowserAutomationClient
import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

/// Handoffs and questions an agent puts to the person (DEV-1467): `browser_handoff` and
/// `browser_ask`.
///
/// A record is one line at the foot of a tab, or a question in the in-app assistant's chat.
/// The calls that wait for it are its waiters; each ends with the record's ending, in words.
/// An ended record answers the same operation again for a few minutes, then goes.
public struct AutomationPersonState: Equatable, Sendable {
	internal var records: [UUID: Record]

	public init() {
		self.records = [:]
	}

	internal struct Record: Equatable, Sendable {
		internal var request: AutomationPersonRequest
		internal var clientID: UUID
		internal var profileID: Profile.ID?
		internal var tabID: BrowserCore.Tab.ID?

		/// The tab's top-level origin when the handoff began, for a sign-in that comes back.
		internal var startOrigin: String?

		/// The tab went to another site since, as a sign-in does.
		internal var leftSite: Bool

		/// The agent's own tab when the handoff began: its losing that is the person taking it.
		internal var wasAgentsTab: Bool

		/// The requests that wait for the record to end.
		internal var waiters: [UUID]
		internal var ending: AutomationPersonResult.Ending?
		internal var choice: Int?
		internal var answer: String?
		internal var since: Date
		internal var expiresAt: Date

		internal init(
			request: AutomationPersonRequest,
			clientID: UUID,
			profileID: Profile.ID?,
			tabID: BrowserCore.Tab.ID?,
			startOrigin: String?,
			wasAgentsTab: Bool,
			since: Date
		) {
			self.request = request
			self.clientID = clientID
			self.profileID = profileID
			self.tabID = tabID
			self.startOrigin = startOrigin
			self.leftSite = false
			self.wasAgentsTab = wasAgentsTab
			self.waiters = []
			self.ending = nil
			self.choice = nil
			self.answer = nil
			self.since = since
			self.expiresAt = since.addingTimeInterval(TimeInterval(request.seconds))
		}

		/// Up at the tab's foot or in the chat.
		internal var isUp: Bool { ending == nil }

		internal var result: AutomationPersonResult {
			.init(
				operationID: request.operationID,
				kind: request.kind,
				ending: ending ?? .shown,
				choice: choice,
				answer: answer,
				seconds: request.seconds
			)
		}
	}

	/// How long an ended record answers the same call again.
	internal static let keepsEnded: TimeInterval = 300

	/// At most this many records, up and ended.
	internal static let maximumRecords: Int = 32
}

@CasePathable
public enum AutomationPersonAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(ObservationAction<Observation>)

	@CasePathable
	public enum UI: Sendable {
		case done(UUID)
		case skip(UUID)
		case choose(UUID, Int)
		case answer(UUID, String)
		case takeOver(UUID)
	}

	@CasePathable
	public enum Event: Sendable {
		case tick(UUID)
	}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Equatable, Sendable {}
}

@Reducer
internal struct AutomationPerson {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.browserEngine)
	private var engine

	@Dependency(\.date.now)
	private var now

	internal enum Monitor: Hashable {
		case operation(UUID)
	}

	internal init() {}

	internal var body: some ReducerOf<Self> {
		CombineReducers(filter: \.automation) {
			Pullback(\.automation.person.ui.done) { state, id in
				guard state.automation.person.records[id]?.request.kind == .handoff
				else { return .none }

				return end(id, .done, state: &state)
			}

			Pullback(\.automation.person.ui.skip) { state, id in
				end(id, .skipped, state: &state)
			}

			Pullback(\.automation.person.ui.choose) { state, value in
				let (id, index) = value
				guard
					let record = state.automation.person.records[id],
					record.isUp,
					record.request.options.indices.contains(index)
				else { return .none }

				state.automation.person.records[id]?.choice = index
				state.automation.person.records[id]?.answer = record.request.options[index]
				return end(id, .answered, state: &state)
			}

			Pullback(\.automation.person.ui.answer) { state, value in
				let (id, text) = value
				let answer = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AutomationPersonRequest.maximumAnswer))
				guard
					!answer.isEmpty,
					state.automation.person.records[id]?.isUp == true,
					state.automation.person.records[id]?.request.kind == .ask
				else { return .none }

				state.automation.person.records[id]?.answer = answer
				return end(id, .answered, state: &state)
			}

			Pullback(\.automation.person.ui.takeOver) { state, id in
				guard
					let record = state.automation.person.records[id],
					record.isUp,
					let tabID = record.tabID
				else { return .none }

				// The tab is the person's from here on: tidying leaves it, and the agent hears so.
				if state.automation.agentTabs[tabID]?.clientID == record.clientID {
					state.automation.agentTabs[tabID] = nil
				}

				// The agent is no longer in control of the page, so its pill fades (DEV-1473).
				state.endAgentControl(where: { id, _ in id == tabID }, now: now)
				return end(id, .tookOver, state: &state)
			}

			Pullback(\.automation.person.event.tick) { state, id in
				guard let record = state.automation.person.records[id], record.isUp
				else { return .cancel(id: Monitor.operation(id)) }

				if let ending = endingNow(record, state: &state) {
					return end(id, ending, state: &state)
				}
				return .none
			}

			// Stop ends what the agent asked of the person too. Its waiting calls already ended
			// with the stop; `finish` words them as the person stopping it.
			Pullback(\.automation.ui.stopClient) { state, clientID in
				let ids = state.automation.person.records.filter { $0.value.isUp && $0.value.clientID == clientID }.keys
				return .merge(ids.map { end($0, .stopped, state: &state) })
			}

			Pullback(\.automation.ui.revokeClient) { state, clientID in
				state.automation.person.records = state.automation.person.records.filter { $0.value.clientID != clientID }
				return .none
			}
		}
	}

	/// What ends a record by itself now: its time, its tab closing, the person taking the tab,
	/// the agent being stopped, or a sign-in coming back to the site it left.
	private func endingNow(
		_ record: AutomationPersonState.Record,
		state: inout State
	) -> AutomationPersonResult.Ending? {
		if record.expiresAt <= now { return .timedOut }
		if state.automationPreferences.clients.first(where: { $0.id == record.clientID })?.isPaused == true {
			return .stopped
		}
		guard let tabID = record.tabID else { return nil }

		guard state.automationTab(tabID) != nil else { return .tabClosed }

		if record.wasAgentsTab, state.automation.agentTabs[tabID]?.clientID != record.clientID {
			return .tookOver
		}
		guard record.request.kind == .handoff, let start = record.startOrigin
		else { return nil }

		let snapshot = MainActor.assumeIsolated { engine.snapshot(tabID) }
		guard let snapshot, !snapshot.navigation.isLoading
		else { return nil }

		let origin = AutomationPerson.origin(snapshot.navigation.url)
		if origin != start, origin != nil {
			state.automation.person.records[record.request.operationID]?.leftSite = true
			return nil
		}
		return record.leftSite && origin == start ? .returned : nil
	}

	/// Ends a record that's up and answers every call waiting for it.
	internal func end(
		_ id: UUID,
		_ ending: AutomationPersonResult.Ending,
		state: inout State
	) -> Effect<Action> {
		guard var record = state.automation.person.records[id], record.isUp
		else { return .none }

		record.ending = ending
		record.expiresAt = now.addingTimeInterval(AutomationPersonState.keepsEnded)
		let waiters = record.waiters
		record.waiters = []
		state.automation.person.records[id] = record
		let result: AutomationResult = .person(record.result)
		var effects: [Effect<Action>] = [.cancel(id: Monitor.operation(id))]
		for waiter in waiters {
			effects.append(BrowserAutomation().finish(waiter, result: result, state: &state))
		}
		return .merge(effects)
	}

	/// The scheme, host and port of a page's address, for telling sites apart.
	internal static func origin(_ url: URL?) -> String? {
		guard
			let url,
			let scheme = url.scheme?.lowercased(),
			["http", "https"].contains(scheme),
			let host = url.host()?.lowercased()
		else { return nil }

		return scheme + "://" + host + (url.port.map { ":\($0)" } ?? "")
	}
}

extension BrowserAutomation {
	/// `browser_handoff` and `browser_ask`, once Arx has the request's snapshots.
	internal func person(
		requestID: UUID,
		client: AutomationClient,
		state: inout State
	) -> Effect<Action> {
		guard
			let pending = state.automation.pending[requestID],
			case let .person(request) = pending.request.operation
		else { return .none }

		@Dependency(\.date.now)
		var now

		// Nobody is there to answer an unattended run: it hears so at once, never a line nobody sees.
		guard !state.automation.isUnattended else {
			let result = AutomationPersonResult(operationID: request.operationID, kind: request.kind, ending: .unattended)
			return finish(requestID, result: .person(result), state: &state)
		}

		// The same call again: it waits for the same line, or hears how it ended.
		if let record = state.automation.person.records[request.operationID] {
			guard record.clientID == pending.request.clientID, record.request.kind == request.kind
			else { return finish(requestID, result: .failure(.duplicateOperation), state: &state) }

			if !record.isUp || request.isOptional {
				return finish(requestID, result: .person(record.result), state: &state)
			}
			state.automation.person.records[request.operationID]?.waiters.append(requestID)
			return waitForUser(requestID, kind: request.kind == .ask ? .question : .handoff, state: state)
		}

		state.automation.person.records = state.automation.person.records.filter { _, record in
			record.isUp || record.expiresAt > now
		}
		guard state.automation.person.records.count < AutomationPersonState.maximumRecords
		else { return finish(requestID, result: .failure(.limitExceeded), state: &state) }

		let tabID = request.targetID.map(BrowserCore.Tab.ID.init(rawValue:))
		var tab: BrowserCore.Tab?
		if let tabID {
			guard
				let found = state.automationTab(tabID),
				AutomationAccess.permitsTab(tabID, client: client, organization: state.automationOrganization(for: client))
			else { return finish(requestID, result: .failure(.denied), state: &state) }

			// One line at a tab's foot at a time.
			guard !state.automation.person.records.values.contains(where: { $0.isUp && $0.tabID == tabID })
			else { return finish(requestID, result: .failure(.busy), state: &state) }

			tab = found
		} else {
			// Only the in-app assistant asks without a tab: in its own chat.
			guard state.automationPreferences.assistantClients.contains(where: { $0.clientID == client.id })
			else { return finish(requestID, result: .failure(.invalidRequest), state: &state) }
		}

		var effects: [Effect<Action>] = []

		// A background tab moves to the person first: they can't act in a page they can't reach.
		if request.kind == .handoff, let tabID, state.isBackgroundTab(tabID) {
			guard let moved = takeOver(tabID, into: nil, windowID: nil, requestID: requestID, state: &state)
			else { return finish(requestID, result: .failure(.staleTarget), state: &state) }

			state.recordAgentTab(tabID, clientID: pending.request.clientID, sessionID: pending.request.sessionID)
			effects.append(moved)
			tab = state.workspace.tabs[id: tabID]
		}

		let snapshot = tabID.flatMap { pending.snapshots[$0] }
		let profileID = tab?.profileID
			?? state.automationPreferences.assistantClients.first(where: { $0.clientID == client.id })?.profileID
		var record = AutomationPersonState.Record(
			request: request,
			clientID: pending.request.clientID,
			profileID: profileID,
			tabID: tabID,
			startOrigin: AutomationPerson.origin(snapshot?.navigation.url),
			wasAgentsTab: tabID.map { state.automation.agentTabs[$0]?.clientID == pending.request.clientID } ?? false,
			since: now
		)

		// A handoff the agent waits for brings its tab forward; an optional one waits to be noticed.
		if request.kind == .handoff, !request.isOptional, let tab {
			effects.append(OrdinaryTabPresentation().focus(tab, state: &state))
		}

		@Dependency(\.continuousClock)
		var clock

		let operationID = request.operationID
		effects.append(
			.run { send in
				while true {
					try await clock.sleep(for: .milliseconds(500))
					await send(.automation(.person(.event(.tick(operationID)))))
				}
			}
			.cancellable(id: AutomationPerson.Monitor.operation(operationID), cancelInFlight: true)
		)

		if request.isOptional {
			state.automation.person.records[operationID] = record
			effects.append(finish(requestID, result: .person(record.result), state: &state))
			return .merge(effects)
		}
		record.waiters = [requestID]
		state.automation.person.records[operationID] = record
		effects.append(waitForUser(requestID, kind: request.kind == .ask ? .question : .handoff, state: state))
		return .merge(effects)
	}
}

extension AutomationPersonRequest {
	/// What the agent hears Arx waits for: "Waiting for the user to …".
	internal var userQuestion: String {
		switch kind {
		case .handoff: "do this in Arx: “\(text)”"
		case .ask: "answer in Arx: “\(text)”"
		}
	}
}

extension AutomationResult {
	/// Stop ends a waiting handoff or question as the person stopping the agent, in words.
	internal func personEnding(for operation: AutomationOperation) -> AutomationResult {
		guard
			case let .person(request) = operation,
			case .failure(.paused) = self
		else { return self }

		return .person(.init(operationID: request.operationID, kind: request.kind, ending: .stopped))
	}
}

extension AppFeature.State {
	/// The line up at a tab's foot, if any.
	internal func personRecord(onTab tabID: BrowserCore.Tab.ID) -> AutomationPersonState.Record? {
		automation.person.records.values
			.filter { $0.isUp && $0.tabID == tabID }
			.min { $0.since < $1.since }
	}

	/// The in-app assistant's oldest question in a profile's chat, if any.
	internal func personQuestion(inChatOf profileID: Profile.ID) -> AutomationPersonState.Record? {
		guard let clientID = automationPreferences.assistantClient(for: profileID)?.id
		else { return nil }

		return automation.person.records.values
			.filter { $0.isUp && $0.tabID == nil && $0.clientID == clientID }
			.min { $0.since < $1.since }
	}
}
