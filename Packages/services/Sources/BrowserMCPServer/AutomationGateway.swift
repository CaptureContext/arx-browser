import AgentToolsClient
import BrowserAutomationClient
import BrowserCore
import Darwin
import Foundation
import Synchronization
import _MCP

internal actor AutomationGateway {
	private let path: String
	private let clientID: UUID
	private let credential: String
	private let sessionID: UUID = .init()
	private let grantInterval: Duration
	private var epoch: UUID?
	private var heartbeat: Task<Void, Never>?

	/// Set when the person ended this session with Disconnect in Settings: the bridge stays ended
	/// and never says hello again (DEV-1558).
	internal private(set) var ended: AutomationFailure?

	/// The hello under way after Arx forgot the session, which every call that hears
	/// `staleSession` meanwhile waits for instead of sending its own (DEV-1558).
	private var reconnecting: Task<Void, any Error>?
	private var grantsChanged: @Sendable (AutomationGrantSummary) async -> Void = { _ in }
	private var heartbeatTick: @Sendable () async -> Void = {}

	/// Documents of snapshots this connection delivered, so an act-and-observe
	/// result can tell whether its fresh snapshot is still the same document.
	private var deliveredDocuments: [String: DeliveredSnapshot] = [:]

	/// The last address seen for each tab, from inventory pages and from `openTab` and `navigate`,
	/// so an answer about a page can name its site skill.
	private var tabAddresses: [UUID: TabAddress] = [:]

	/// Site skills this connection already named; each is named once.
	private var namedSiteSkills: Set<String> = []

	/// Requests that went on waiting for the user, by their operation, so the same call again
	/// collects the open request instead of sending a new one (DEV-1024).
	private var waiting: [String: Waiting] = [:]
	internal private(set) var grants: AutomationGrantSummary = .init()

	internal init(
		path: String,
		clientID: UUID,
		credential: String,
		grantInterval: Duration = .seconds(2)
	) {
		self.path = path
		self.clientID = clientID
		self.credential = credential
		self.grantInterval = grantInterval
	}

	/// Called after the grant the helper last saw changes, so the server can tell its client.
	internal func onGrantsChanged(_ handler: @escaping @Sendable (AutomationGrantSummary) async -> Void) {
		self.grantsChanged = handler
	}

	/// Called after every successful grant poll, for work that follows the same cadence.
	internal func onHeartbeat(_ handler: @escaping @Sendable () async -> Void) {
		self.heartbeatTick = handler
	}

	/// The document a delivered snapshot belongs to, if this connection delivered it recently.
	internal func deliveredDocument(snapshotID: String) -> DeliveredSnapshot? {
		deliveredDocuments[snapshotID]
	}

	/// Every granted item, page by page, bounded so a huge workspace cannot stall the helper.
	internal func fullInventory(maximumPages: Int = 20) async -> Result<AutomationInventory, AutomationFailure> {
		var cursor: String?
		var inventory = AutomationInventory(items: [])
		for _ in 0..<maximumPages {
			switch await perform(.inventory(cursor: cursor, limit: 100)) {
			case let .inventory(page):
				inventory.items += page.items
				inventory.presentations = page.presentations
				inventory.profiles = page.profiles
				inventory.windows = page.windows
				inventory.chromeAppearance = page.chromeAppearance
				guard let next = page.nextCursor else { return .success(inventory) }
				cursor = next

			case let .failure(failure):
				return .failure(failure)

			default:
				return .failure(.invalidRequest)
			}
		}
		return .failure(.limitExceeded)
	}

	/// The granted tabs' current revisions.
	internal func changes() async -> Result<AutomationChangeDigest, AutomationFailure> {
		guard epoch != nil else { return .failure(.staleSession) }
		do {
			switch try await send(.changes) {
			case let .changes(digest): return .success(digest)
			case let .failure(error): return .failure(error)
			default: return .failure(.invalidRequest)
			}
		} catch {
			return .failure(error as? AutomationFailure ?? .disconnected)
		}
	}

	internal func initialize() async throws {
		guard epoch == nil, heartbeat == nil else { throw AutomationFailure.staleSession }
		try await hello(isFirst: true)
		let interval = grantInterval

		// Polling the grant doubles as the keep-alive, and reconnects once Arx is back after a
		// restart or the Mac's sleep (DEV-1558). A grant change updates the session in place;
		// only Disconnect in Settings or a removed client stops it.
		self.heartbeat = Task { [weak self] in
			while !Task.isCancelled {
				do { try await Task.sleep(for: interval) } catch { return }
				guard let self, await self.refreshGrants() else { return }
			}
		}
	}

	/// Opens this bridge's session in Arx, again after Arx forgot it, under the same session ID,
	/// so Settings › MCP shows the same bridge.
	private func hello(isFirst: Bool) async throws {
		switch try await exchange(.hello) {
		case let .hello(epoch):
			self.epoch = epoch
			guard case let .grants(current) = try await exchange(.grants), current != grants else { return }
			grants = current
			if !isFirst { await grantsChanged(current) }

		case .failure(.sessionDisconnected):
			end(.sessionDisconnected)
			throw AutomationFailure.sessionDisconnected

		case let .failure(error):
			throw error

		default:
			throw AutomationFailure.invalidRequest
		}
	}

	/// Says hello again after Arx answered `staleSession` under `stale`: Arx restarted, or the
	/// session expired while the Mac slept. One hello for every call that heard it.
	private func reconnect(after stale: UUID?) async throws {
		if let ended { throw ended }
		if let reconnecting { return try await reconnecting.value }
		guard epoch == stale else { return }

		// What this connection knew about the old session is no evidence for the new one: its
		// snapshots and the requests that waited for the user there.
		deliveredDocuments.removeAll()
		waiting.removeAll()
		let task = Task { try await self.hello(isFirst: false) }
		reconnecting = task
		defer { reconnecting = nil }
		try await task.value
	}

	/// Sends one message under the current session. When Arx refuses it as `staleSession`, it
	/// refused before running anything, so the bridge reconnects and, for a message that is
	/// safe to send twice, sends it once more. A request runs at most once: Arx checks the
	/// session before it starts one, and a request that started and then lost its session ends
	/// as `disconnected`, never `staleSession` (DEV-1558).
	private func send(_ payload: AutomationIPC.Payload) async throws -> AutomationIPC.Reply {
		if let ended { return .failure(ended) }
		let used = epoch
		let reply = try await exchange(payload)
		switch reply {
		case .failure(.sessionDisconnected):
			end(.sessionDisconnected)
			return reply

		case .failure(.staleSession):
			do {
				try await reconnect(after: used)
			} catch {
				return .failure(error as? AutomationFailure ?? .staleSession)
			}
			guard payload.isResentAfterReconnecting else { return reply }
			return try await exchange(payload)

		default:
			return reply
		}
	}

	private func end(_ failure: AutomationFailure) {
		ended = failure
		heartbeat?.cancel()
		heartbeat = nil
	}

	internal func perform(_ operation: AutomationOperation) async -> AutomationResult {
		guard epoch != nil else { return .failure(.staleSession) }
		if Task.isCancelled { return interrupted(operation, failure: .cancelled, submitted: false) }

		// The same call again, after it returned waitingForUser: collect the open request.
		let key = Self.waitingKey(operation)
		let open = key.flatMap { waiting[$0] }.flatMap { $0.matches(operation) ? $0 : nil }
		let id = open?.requestID ?? UUID()
		return await withTaskCancellationHandler {
			do {
				let reply: AutomationIPC.Reply = if let open {
					.waitingForUser(open.wait)
				} else {
					try await send(.request(id, operation))
				}
				switch reply {
				case let .result(result):
					remember(result)
					rememberAddresses(operation, result: result)
					return result

				case let .failure(error):
					return .failure(error)

				case let .waitingForUser(wait):
					return try await waitForUser(id, operation: operation, key: key, wait: wait)

				default:
					return interrupted(operation, failure: .invalidRequest, submitted: true)
				}
			} catch is CancellationError {
				return interrupted(operation, failure: .cancelled, submitted: true)
			} catch {
				return interrupted(
					operation,
					failure: error as? AutomationFailure ?? .disconnected,
					submitted: true
				)
			}
		} onCancel: {
			Task { await self.cancel(id) }
		}
	}

	/// Waits for the user's answer in short polls, telling the client what Arx asks, until the
	/// call's limit. Past it, the request stays open in Arx and the call says so.
	private func waitForUser(
		_ id: UUID,
		operation: AutomationOperation,
		key: String?,
		wait: AutomationUserWait
	) async throws -> AutomationResult {
		let policy = Self.userWait ?? .init()
		if let key {
			// Arx keeps at most four requests a connection open, so the oldest entries are spent.
			if waiting.count >= 16, waiting[key] == nil, let oldest = waiting.min(by: { $0.value.since < $1.value.since }) {
				waiting[oldest.key] = nil
			}
			waiting[key] = .init(
				requestID: id,
				operation: operation,
				wait: wait,
				byCall: policy.call != nil,
				since: .now
			)
		}
		let deadline = ContinuousClock.now.advanced(by: policy.limit)
		var wait = wait
		policy.note.asked.withLock { $0 = wait }
		while true {
			await policy.progress("Waiting for the user to " + wait.question + ".")
			let remaining = ContinuousClock.now.duration(to: deadline)
			guard remaining > .zero else { break }

			let seconds = max(1, min(Self.pollSeconds, Int(remaining.components.seconds)))
			switch try await send(.wait(id, seconds: seconds)) {
			case let .result(result):
				if let key { waiting[key] = nil }
				remember(result)
				rememberAddresses(operation, result: result)
				return result

			case let .failure(error):
				if let key { waiting[key] = nil }
				return interrupted(operation, failure: error, submitted: true)

			case let .waitingForUser(next):
				if !next.question.isEmpty { wait = next }
				if let key { waiting[key]?.wait = wait }
				policy.note.asked.withLock { $0 = wait }

			default:
				if let key { waiting[key] = nil }
				return interrupted(operation, failure: .invalidRequest, submitted: true)
			}
		}
		policy.note.wait.withLock { $0 = wait }
		return .failure(.waitingForUser)
	}

	/// What the same call again finds an open request by. Inside a tool call: the call's tool
	/// and arguments, and which of its requests this is, since parsing may generate fields (a
	/// batch's ID, a new rule's ID) and some requests carry no operation ID. Otherwise the
	/// operation's own ID.
	private static func waitingKey(_ operation: AutomationOperation) -> String? {
		if let call = userWait?.call { return call.nextRequest() }
		if case let .batch(plan) = operation { return plan.batchID.uuidString }
		return operation.mutationID?.uuidString
	}

	private static let pollSeconds: Int = 10

	/// How long one tool call waits for the user, and how it says it waits (DEV-1024).
	internal struct UserWait: Sendable {
		internal var limit: Duration
		internal var progress: @Sendable (String) async -> Void

		/// What the call still waits for when it gives up, for its result to name.
		internal let note: Note

		/// The tool call, when the server knows it: its tool and canonical arguments.
		internal let call: Call?

		internal init(
			limit: Duration = .seconds(15),
			call: String? = nil,
			progress: @escaping @Sendable (String) async -> Void = { _ in }
		) {
			self.limit = limit
			self.progress = progress
			self.note = .init()
			self.call = call.map(Call.init)
		}

		/// Numbers the requests one tool call makes, in order.
		internal final class Call: Sendable {
			internal let identity: String
			private let count: Mutex<Int> = .init(0)

			internal init(_ identity: String) {
				self.identity = identity
			}

			internal func nextRequest() -> String {
				let index = count.withLock { value in
					defer { value += 1 }
					return value
				}
				return identity + "#" + String(index)
			}

			/// The number the next request gets.
			internal var position: Int {
				count.withLock { $0 }
			}

			/// Numbers the next request `position`, for the same call again to reach a request it
			/// made after others it no longer repeats (DEV-1072).
			internal func resume(at position: Int) {
				count.withLock { $0 = position }
			}
		}

		internal final class Note: Sendable {
			internal let wait: Mutex<AutomationUserWait?> = .init(nil)

			/// What Arx asked the person while the call waited, for its result to say they approved,
			/// declined or didn't answer it (DEV-1465).
			internal let asked: Mutex<AutomationUserWait?> = .init(nil)

			/// Why the call's latest request was refused, when Arx said (DEV-1459).
			internal let denial: Mutex<AutomationDenial?> = .init(nil)

			internal init() {}
		}
	}

	/// The current tool call's wait, set by the server around each call.
	@TaskLocal
	internal static var userWait: UserWait?

	/// `denied` for a tab the client's inventory doesn't list, noted as out of its reach (DEV-1459).
	internal static func outOfReach<Value>() -> Result<Value, AutomationFailure> {
		userWait?.note.denial.withLock { $0 = .init(source: .outOfReach) }
		return .failure(.denied)
	}

	internal static func outOfReach() -> AutomationResult {
		userWait?.note.denial.withLock { $0 = .init(source: .outOfReach) }
		return .failure(.denied)
	}

	private struct Waiting: Sendable {
		internal var requestID: UUID
		internal var operation: AutomationOperation
		internal var wait: AutomationUserWait

		/// Keyed by the call's own arguments, which already match.
		internal var byCall: Bool
		internal var since: ContinuousClock.Instant

		internal func matches(_ other: AutomationOperation) -> Bool {
			byCall || operation == other
		}
	}

	private func interrupted(
		_ operation: AutomationOperation,
		failure: AutomationFailure,
		submitted: Bool
	) -> AutomationResult {
		if case let .scroll(request) = operation {
			return .scroll(.init(
				operationID: request.operationID,
				disposition: submitted ? .possiblyDispatched : .notDispatched,
				failure: failure
			))
		}
		if case let .form(request) = operation {
			return .form(.init(
				operationID: request.operationID,
				disposition: submitted ? .possiblyDispatched : .notDispatched,
				failure: failure
			))
		}
		guard case let .click(request) = operation else { return .failure(failure) }

		// Once a local exchange starts, a lost connection cannot establish whether
		// native dispatch occurred. Never turn that ambiguity into a safe retry.
		return .click(.init(
			operationID: request.operationID,
			disposition: submitted ? .possiblyDispatched : .notDispatched,
			failure: failure
		))
	}

	internal func disconnect() async {
		heartbeat?.cancel()
		heartbeat = nil
		guard epoch != nil, ended == nil else { return }
		_ = try? await exchange(.disconnect)
		epoch = nil
	}

	/// Resolves the focused-tab alias in Arx at the moment of the call.
	internal func focusedTab() async -> Result<AutomationFocusedTab, AutomationFailure> {
		guard epoch != nil else { return .failure(.staleSession) }
		do {
			switch try await send(.focusedTab) {
			case let .focusedTab(tab): return .success(tab)
			case let .failure(error): return .failure(error)
			default: return .failure(.invalidRequest)
			}
		} catch {
			return .failure(error as? AutomationFailure ?? .disconnected)
		}
	}

	/// One heartbeat: false once polling is pointless (the session was disconnected in Settings,
	/// or its client removed). While Arx is away it goes on, to reconnect when Arx is back.
	private func refreshGrants() async -> Bool {
		guard let reply = try? await send(.grants) else { return true }
		let current: AutomationGrantSummary
		switch reply {
		case let .grants(grants): current = grants
		case .failure(.sessionDisconnected), .failure(.invalidCredential): return false
		default: return true
		}

		if current != grants {
			grants = current

			// Snapshots read under the old grant are not evidence for the new one.
			deliveredDocuments.removeAll()
			await grantsChanged(current)
		}
		await heartbeatTick()
		return true
	}

	private func remember(_ result: AutomationResult) {
		guard case let .inspection(inspection) = result else { return }
		if deliveredDocuments.count >= 64 { deliveredDocuments.removeAll() }
		deliveredDocuments[inspection.snapshot.snapshotID] = .init(
			targetID: inspection.request.targetID,
			documentID: inspection.snapshot.documentID
		)
	}

	private func rememberAddresses(
		_ operation: AutomationOperation,
		result: AutomationResult
	) {
		switch (operation, result) {
		case let (_, .inventory(page)):
			// A tab without an http(s) address drops the one remembered for it.
			for item in page.items where item.kind == .tab {
				remember(
					item.url.flatMap(URL.init(string:)).map { TabAddress(url: $0, revision: item.revision) },
					forTab: item.id
				)
			}

		case let (.command(command), .command(receipt)) where receipt.status != .cancelled && command.action == .selectTab:
			// Arx accepts a selection only at the tab's current revision, with any alias resolved.
			tabAddresses[command.targetID]?.confirmedRevision = command.expectedRevision

		case let (.command(command), .command(receipt)) where receipt.status != .cancelled:
			guard [.openTab, .navigate].contains(command.action), let url = command.url
			else { return }

			// openTab answers with the new tab; navigate acts on its target. The new page's
			// revision isn't known until the inventory lists it.
			let tab: UUID? = command.action == .openTab ? receipt.targetID : receipt.targetID ?? command.targetID
			if let tab { remember(TabAddress(url: url, revision: nil), forTab: tab) }

		case let (.inspect(request), .inspection):
			tabAddresses[request.targetID]?.confirmedRevision = request.expectedRevision

		default:
			break
		}
	}

	/// Keeps at most 1,024 addresses: a new tab past that pushes out an older one.
	private func remember(
		_ address: TabAddress?,
		forTab id: UUID
	) {
		if address != nil, tabAddresses[id] == nil, tabAddresses.count >= 1024 {
			tabAddresses.remove(at: tabAddresses.startIndex)
		}
		tabAddresses[id] = address
	}

	/// The site skill for a tab's page that this connection hasn't named yet.
	///
	/// A page can change without the server seeing it (a link, back, the user), so the address
	/// counts only for the page it was read with. ``Page/openedNow``: `openTab` or `navigate` just
	/// set it. ``Page/confirmed``: the page this connection last read or selected, when Arx
	/// accepted that at the revision the inventory listed.
	internal func unnamedSiteSkill(
		forTab id: UUID,
		page: Page
	) -> AgentSiteSkill? {
		guard let address = tabAddresses[id]
		else { return nil }

		let isCurrent: Bool = switch page {
		case .openedNow: address.revision == nil
		case .confirmed: address.revision != nil && address.confirmedRevision == address.revision
		}
		guard isCurrent
		else { return nil }

		return AgentSiteSkill.matching(address.url).first { !namedSiteSkills.contains($0.name) }
	}

	internal func markNamed(_ skill: AgentSiteSkill) {
		namedSiteSkills.insert(skill.name)
	}

	internal enum Page: Equatable, Sendable {
		case openedNow
		case confirmed
	}

	private struct TabAddress: Sendable {
		var url: URL

		/// The tab's revision when the inventory listed this address; `nil` from `openTab` or `navigate`.
		var revision: String?

		/// The revision this connection's last successful page read or `selectTab` asked for.
		var confirmedRevision: String?
	}

	internal struct DeliveredSnapshot: Equatable, Sendable {
		internal var targetID: UUID
		internal var documentID: String

		internal init(
			targetID: UUID,
			documentID: String
		) {
			self.targetID = targetID
			self.documentID = documentID
		}
	}

	private func cancel(_ id: UUID) async { _ = try? await exchange(.cancel(id)) }

	private func exchange(_ payload: AutomationIPC.Payload) async throws -> AutomationIPC.Reply {
		let reply = try await LocalAutomationSocket.exchange(
			path: path,
			envelope: .init(
				clientID: clientID,
				credential: credential,
				sessionID: sessionID,
				epoch: payload.isHello ? nil : epoch,
				payload: payload,
				helper: payload.isHello ? Self.helperInfo() : nil
			)
		)

		// Why a request was refused reaches the call's result beside it (DEV-1459); everything
		// else here reads the plain result.
		switch (payload, reply) {
		case let (_, .denied(result, denial)):
			Self.userWait?.note.denial.withLock { $0 = denial }
			return .result(result)

		case (.request, _), (.wait, _):
			Self.userWait?.note.denial.withLock { $0 = nil }
			return reply

		default:
			return reply
		}
	}

	/// This helper as Settings › MCP shows its session: its process, the process that started it
	/// and the folder it runs in (DEV-1456).
	internal static func helperInfo() -> AutomationHelperInfo {
		let parent = getppid()
		var name = [CChar](repeating: 0, count: 64)
		let length = proc_name(parent, &name, UInt32(name.count))
		let parentName: String? = length > 0
			? String(decoding: name.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
			: nil
		return AutomationHelperInfo(
			processID: getpid(),
			parentProcessID: parent,
			parentName: parentName,
			workingDirectory: FileManager.default.currentDirectoryPath,
			readsDenials: true
		).bounded
	}
}

extension AutomationGateway {
	/// The name the MCP client gave when it connected, for errors to name the bridge (DEV-1558).
	internal static let clientName: Mutex<String?> = .init(nil)

	/// Failures about this bridge's session, which name the bridge so the person can find its row
	/// in Settings › MCP (DEV-1558).
	internal static func namesBridge(_ failure: AutomationFailure) -> Bool {
		[.staleSession, .sessionDisconnected, .invalidCredential, .tooManySessions].contains(failure)
	}

	/// "This bridge is arx mcp process 4321, started by claude in arx-browser, for the MCP client
	/// claude-code." The process and its starter are what its row in Settings › MCP shows.
	internal static func bridgeSentence(_ helper: AutomationHelperInfo = helperInfo(), client: String? = clientName.withLock({ $0 })) -> String {
		var sentence = "This bridge is arx mcp process " + String(helper.processID)
		let folder = helper.workingDirectory.map { URL(fileURLWithPath: $0).lastPathComponent }
		switch (helper.parentName, folder) {
		case let (name?, folder?): sentence += ", started by " + name + " in " + folder
		case let (name?, nil): sentence += ", started by " + name
		case let (nil, folder?): sentence += ", running in " + folder
		case (nil, nil): break
		}
		if let client, !client.isEmpty { sentence += ", for the MCP client " + client }
		return sentence + "."
	}

	internal static func bridgeValue(_ helper: AutomationHelperInfo = helperInfo(), client: String? = clientName.withLock({ $0 })) -> Value {
		var value: [String: Value] = ["processID": .int(Int(helper.processID))]
		if let name = helper.parentName { value["startedBy"] = .string(name) }
		if let folder = helper.workingDirectory { value["folder"] = .string(folder) }
		if let client, !client.isEmpty { value["client"] = .string(client) }
		return .object(value)
	}
}

extension AutomationIPC.Payload {
	fileprivate var isHello: Bool {
		if case .hello = self { return true }
		return false
	}

	/// Sent once more after a reconnect. Arx checks the session before anything else, so a
	/// `staleSession` reply means none of these ran. A `wait` or `cancel` names a request of
	/// the old session, which the new one doesn't have.
	fileprivate var isResentAfterReconnecting: Bool {
		switch self {
		case .request, .changes, .focusedTab, .grants, .ping: true
		default: false
		}
	}
}
