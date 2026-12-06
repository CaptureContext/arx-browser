import AppKit
import AppUI
import BrowserCore
import Foundation
import UserNotifications
import _ComposableArchitecture

/// An agent's request that waits for the person's yes, shown where they are and louder only when
/// they look away (DEV-1464, after Yab's ladder in `.agents/research/yab-agent-experience.md` › 4).
///
/// - Arx in front: the approval card shows in every browser window, so the front one has it, and
///   the tab it's about is marked in the sidebar. No sound, no notification.
/// - Arx behind: a Time Sensitive notification with the question, and the Dock icon bounces until
///   the person comes back. Still waiting three minutes later, it says so once more.
///
/// Answered anywhere, the request leaves the queue, and its notification goes with it.
public struct AgentNeedsYou: Equatable, Sendable {
	/// Waiting requests by request ID, in the order they began to wait.
	public var order: [UUID]

	/// Requests with a notification posted or one on its way, to take back once they're answered.
	public var notified: Set<UUID>

	/// Whether the Dock icon was asked to bounce and nothing has stopped it.
	public var requestsAttention: Bool

	public init(
		order: [UUID] = [],
		notified: Set<UUID> = [],
		requestsAttention: Bool = false
	) {
		self.order = order
		self.notified = notified
		self.requestsAttention = requestsAttention
	}

	/// How long a request waits behind Arx before its reminder.
	public static let reminderDelay: Duration = .seconds(180)

	/// Notification Center's identifier for a request's notification.
	public static func notificationIdentifier(_ requestID: UUID) -> String {
		"arx-agent-approval:" + requestID.uuidString
	}
}

/// A notification for a request that waits.
public struct AgentNeedsYouNotice: Equatable, Sendable {
	public var identifier: String

	/// "Claude Code needs your answer in Arx".
	public var title: String

	/// The tab or place the request is about.
	public var subtitle: String

	/// What the request does, or the reminder that names it.
	public var body: String

	public init(
		identifier: String,
		title: String,
		subtitle: String,
		body: String
	) {
		self.identifier = identifier
		self.title = title
		self.subtitle = subtitle
		self.body = body
	}
}

/// Notification Center and the Dock, for requests that wait while Arx is behind.
public struct AgentNeedsYouClient: Sendable {
	public var notify: @Sendable (AgentNeedsYouNotice) async -> Void
	public var withdraw: @Sendable ([String]) async -> Void
	public var requestAttention: @MainActor @Sendable () -> Void
	public var cancelAttention: @MainActor @Sendable () -> Void

	public init(
		notify: @escaping @Sendable (AgentNeedsYouNotice) async -> Void,
		withdraw: @escaping @Sendable ([String]) async -> Void,
		requestAttention: @escaping @MainActor @Sendable () -> Void,
		cancelAttention: @escaping @MainActor @Sendable () -> Void
	) {
		self.notify = notify
		self.withdraw = withdraw
		self.requestAttention = requestAttention
		self.cancelAttention = cancelAttention
	}
}

extension AgentNeedsYouClient: DependencyKey {
	public static var liveValue: Self {
		let attention = DockAttention()
		return .init(
			notify: { notice in await AgentNeedsYouNotifications.post(notice) },
			withdraw: { identifiers in
				UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
				UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
			},
			requestAttention: { attention.request() },
			cancelAttention: { attention.cancel() }
		)
	}

	public static var testValue: Self {
		.init(
			notify: unimplemented("AgentNeedsYouClient.notify"),
			withdraw: unimplemented("AgentNeedsYouClient.withdraw"),
			requestAttention: unimplemented("AgentNeedsYouClient.requestAttention"),
			cancelAttention: unimplemented("AgentNeedsYouClient.cancelAttention")
		)
	}
}

extension DependencyValues {
	public var agentNeedsYou: AgentNeedsYouClient {
		get { self[AgentNeedsYouClient.self] }
		set { self[AgentNeedsYouClient.self] = newValue }
	}
}

/// The Dock bounce: `.criticalRequest` keeps it up until Arx comes to the front.
@MainActor
private final class DockAttention: @unchecked Sendable {
	private var pending: Int?

	internal func request() {
		cancel()
		let id = NSApp.requestUserAttention(.criticalRequest)
		pending = id == 0 ? nil : id
	}

	internal func cancel() {
		guard let pending else { return }
		NSApp.cancelUserAttentionRequest(pending)
		self.pending = nil
	}
}

/// Posts through Arx's own process, as its WebKit pages' notifications do (DEV-885). A click
/// brings Arx forward, where the card waits in the front window.
private enum AgentNeedsYouNotifications {
	@MainActor
	static func post(_ notice: AgentNeedsYouNotice) async {
		let center = UNUserNotificationCenter.current()
		let settings = await center.notificationSettings()
		switch settings.authorizationStatus {
		case .notDetermined:
			guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }

		case .denied:
			return

		default:
			break
		}

		let content = UNMutableNotificationContent()
		content.title = notice.title
		content.subtitle = notice.subtitle
		content.body = notice.body
		content.sound = .default
		content.threadIdentifier = "arx-agent-approvals"

		// Breaks through Focus only once Arx has the Time Sensitive entitlement; until then
		// macOS delivers it as an ordinary notification, and Focus holds it back.
		content.interruptionLevel = .timeSensitive
		try? await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
	}
}

// MARK: - Queue

extension AutomationState.Pending {
	/// Waits for the person's yes on the approval card.
	internal var waitsForApproval: Bool {
		awaitingApproval
		&& !approved
		&& (request.operation.mutationID != nil || request.operation.isBatch)
	}
}

extension AutomationState {
	/// Requests that wait for the person's yes, in no order.
	internal var waitingApprovalIDs: Set<UUID> {
		Set(pending.lazy.filter { $0.value.waitsForApproval }.map(\.key))
	}

	/// Requests that wait for the person's yes, oldest first: the card shows the first.
	public var approvalQueue: [Pending] {
		let ordered = needsYou.order.compactMap { pending[$0] }.filter(\.waitsForApproval)
		guard ordered.count != waitingApprovalIDs.count else { return ordered }

		// Anything the order missed goes last, in a stable order.
		let listed = Set(ordered.map(\.request.id))
		let rest = pending.values
			.filter { $0.waitsForApproval && !listed.contains($0.request.id) }
			.sorted { $0.request.id.uuidString < $1.request.id.uuidString }
		return ordered + rest
	}

	/// Tabs a waiting request acts on, for the sidebar's "needs you" mark.
	internal var tabsNeedingYou: Set<BrowserCore.Tab.ID> {
		Set(approvalQueue.flatMap(tabsNeedingYou(by:)))
	}

	/// The tabs one waiting request is about.
	internal func tabsNeedingYou(by pending: Pending) -> [BrowserCore.Tab.ID] {
		pending.request.operation.needsYouTargets.map(BrowserCore.Tab.ID.init(rawValue:))
	}
}

extension AutomationOperation {
	/// What a waiting request is about: the tab it acts in or on.
	fileprivate var needsYouTargets: [UUID] {
		switch self {
		case let .command(command): [command.targetID]
		case let .media(request): request.targetID.map { [$0] } ?? []
		case let .passwordSignIn(request): [request.targetID]
		default: pageTargets
		}
	}
}

// MARK: - Showing it

extension AppFeature.State {
	/// Where a waiting approval shows. The card is in every browser window, so a window that's
	/// open already has it, and none is brought forward over the person's work. Only with no
	/// window open does the main window open for it.
	internal mutating func showWaitingApproval() {
		guard !windowIsOpen, windows.isEmpty else { return }

		// Held back by launch onboarding, the approval shows once the window opens (DEV-838).
		if openMainWindow() { focusedWindowID = main.id }
	}

	/// What the notification for a waiting request says.
	internal func needsYouNotice(
		_ requestID: UUID,
		reminder: Bool
	) -> AgentNeedsYouNotice? {
		guard
			let pending = automation.pending[requestID],
			let client = automationClient(for: pending.request)
		else { return nil }

		let action = pending.request.operation.needsYouSummary
		return .init(
			identifier: AgentNeedsYou.notificationIdentifier(requestID),
			title: String.localized(.appUI.automation.needsYouTitle(client.name)),
			subtitle: pending.request.operation.needsYouTargets.first.flatMap(needsYouPlaceName) ?? "",
			body: reminder ? String.localized(.appUI.automation.needsYouReminder(action)) : action
		)
	}

	private func needsYouPlaceName(_ id: UUID) -> String? {
		let tabID = BrowserCore.Tab.ID(rawValue: id)
		return workspace.tabs[id: tabID]?.displayTitle
		?? automation.agentSpaces.lazy.compactMap { $0.tabs[id: tabID]?.displayTitle }.first
	}
}

extension AutomationOperation {
	/// What the request does, in the approval card's words.
	fileprivate var needsYouSummary: String {
		switch self {
		case let .command(command): command.action.title
		case .click: String.localized(.appUI.automation.click)
		case let .form(form): form.kind.title
		case .scroll: String.localized(.appUI.automation.scroll)
		case .findInPage: String.localized(.appUI.automation.findInPage)
		case let .dialog(dialog):
			String.localized(dialog.action == .accept ? .appUI.automation.acceptDialog : .appUI.automation.dismissDialog)
		case .media: String.localized(.appUI.automation.mediaControl)
		case .settings: String.localized(.appUI.automation.settingsChange)
		case .script: String.localized(.appUI.automation.runScript)
		case .passwordSignIn: String.localized(.appUI.automation.passwordSignIn)
		case let .batch(plan): String.localized(.appUI.automation.batch(plan.steps.count))
		case .saveFile: String.localized(.appUI.automation.saveFile)
		case .inventory, .inspect, .wait, .capture, .record, .signIn, .data, .link, .load, .pdf, .logs, .person:
			String.localized(.appUI.automation.approval)
		}
	}
}

// MARK: - Escalation

extension Reducer where State == AppFeature.State, Action == AppFeature.Action {
	/// Keeps the queue in arrival order, and says a waiting request louder only while Arx is
	/// behind: a notification and the Dock at once, and a reminder after `reminderDelay`.
	/// Answered anywhere, its notification goes; Arx coming forward takes them all back.
	internal func escalatingWaitingApprovals() -> some Reducer<State, Action> {
		self
			.onChange(of: { $0.automation.waitingApprovalIDs }, reduce: { state, previous, current in
				let added = current.subtracting(previous).sorted { $0.uuidString < $1.uuidString }
				let removed = previous.subtracting(current)

				state.automation.needsYou.order.removeAll { !current.contains($0) }
				state.automation.needsYou.order += added.filter { !state.automation.needsYou.order.contains($0) }

				var effects: [Effect<Action>] = []
				let answered = removed.intersection(state.automation.needsYou.notified)
				if !answered.isEmpty {
					state.automation.needsYou.notified.subtract(answered)
					effects.append(withdrawing(answered))
				}
				if current.isEmpty, state.automation.needsYou.requestsAttention {
					state.automation.needsYou.requestsAttention = false
					effects.append(cancellingAttention())
				}
				if !state.media.automaticEntry.isApplicationActive, !added.isEmpty {
					effects.append(escalating(added, state: &state))
				}
				return .merge(effects)
			})
			.onChange(of: { $0.media.automaticEntry.isApplicationActive }, reduce: { state, _, isActive in
				if isActive {
					// The card is in sight again: nothing else needs to say it.
					let notified = state.automation.needsYou.notified
					state.automation.needsYou.notified = []
					var effects: [Effect<Action>] = notified.isEmpty ? [] : [withdrawing(notified)]
					if state.automation.needsYou.requestsAttention {
						state.automation.needsYou.requestsAttention = false
						effects.append(cancellingAttention())
					}
					return .merge(effects)
				}

				// The person looked away from a card they saw: only the reminder.
				let waiting = state.automation.needsYou.order.filter { state.automation.waitingApprovalIDs.contains($0) }
				return .merge(waiting.compactMap { reminding($0, state: &state) })
			})
	}

	/// The notification and Dock bounce for requests that began waiting behind Arx, with each
	/// one's reminder.
	private func escalating(
		_ ids: [UUID],
		state: inout State
	) -> Effect<Action> {
		@Dependency(\.agentNeedsYou)
		var client

		let notices = ids.compactMap { state.needsYouNotice($0, reminder: false) }
		state.automation.needsYou.notified.formUnion(ids)
		state.automation.needsYou.requestsAttention = true
		let reminders = ids.compactMap { reminding($0, state: &state) }
		return .merge(
			[.run { _ in
				await client.requestAttention()
				for notice in notices { await client.notify(notice) }
			}] + reminders
		)
	}

	/// Says a request once more after `reminderDelay`, unless it's answered or Arx comes forward.
	private func reminding(
		_ id: UUID,
		state: inout State
	) -> Effect<Action>? {
		@Dependency(\.agentNeedsYou)
		var client
		@Dependency(\.continuousClock)
		var clock

		guard let notice = state.needsYouNotice(id, reminder: true) else { return nil }
		state.automation.needsYou.notified.insert(id)
		state.automation.needsYou.requestsAttention = true
		return .run { _ in
			try await clock.sleep(for: AgentNeedsYou.reminderDelay)
			await client.requestAttention()
			await client.notify(notice)
		}
		.cancellable(id: NeedsYouReminder(requestID: id), cancelInFlight: true)
	}

	private func withdrawing(_ ids: Set<UUID>) -> Effect<Action> {
		@Dependency(\.agentNeedsYou)
		var client

		let identifiers = ids.sorted { $0.uuidString < $1.uuidString }.map(AgentNeedsYou.notificationIdentifier)
		return .merge(
			ids.map { .cancel(id: NeedsYouReminder(requestID: $0)) }
			+ [.run { _ in await client.withdraw(identifiers) }]
		)
	}

	private func cancellingAttention() -> Effect<Action> {
		@Dependency(\.agentNeedsYou)
		var client

		return .run { _ in await client.cancelAttention() }
	}
}

private struct NeedsYouReminder: Hashable, Sendable {
	var requestID: UUID
}
