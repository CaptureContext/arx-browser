import AgentClient
import AppUI
import BrowserCore
import BrowserWorkspaceClient
import ChatFeature
import Foundation
import MainFeature
import SettingsFeature
import _ComposableArchitecture

@CasePathable
public enum AIAutomationAction: Sendable {
	/// Tabs that became pinned tabs in one organization change.
	case tabsPinned([BrowserCore.Tab.ID])

	/// An automation picked in a tab's menu.
	case run(automationID: UUID, tabID: BrowserCore.Tab.ID)

	/// The assistant's whole answer for a run.
	case answered(runID: UUID, String)

	/// The assistant failed, or isn't available.
	case failed(runID: UUID)

	/// Stop in Activity.
	case stop(runID: UUID)

	/// Allow Automations went off: every run stops.
	case stopAll
}

/// AI automations (DEV-1513): a tab is pinned, or the person picks an automation in a tab's menu,
/// and the tab's profile's assistant is asked about that tab; its answer is applied by Arx, never
/// by the assistant.
///
/// What a run may do follows the agents' permission model (`AIAutomationScope`): the run holds
/// the capabilities its action needs (`read` and `organize` to rename) for its one tab, applied as
/// a "destructive only" approval policy would, so a change the person can undo with ⌘Z and nothing
/// more. The assistant gets the tab's title and address as untrusted context, no page text and no
/// browser tools (`browserAccess: nil`), and its answer only ever becomes the new title, cut to one
/// short line. The provider's transcript is discarded once the run ends. Settings' Activity lists
/// each run, and Stop or turning automations off cancels the ones still running.
@Reducer
internal struct AIAutomations {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.agentProviders)
	private var providers

	@Dependency(\.agentConversations)
	private var conversations

	@Dependency(\.uuid)
	private var uuid

	@Dependency(\.date.now)
	private var now

	private struct RunID: Hashable, Sendable {
		var id: UUID
	}

	internal var body: some ReducerOf<Self> {
		CombineReducers(filter: \.aiAutomation) {
			Pullback(\.aiAutomation.tabsPinned) { state, ids in
				@SharedReader(.aiAutomations)
				var preferences
				let automations = preferences.active(for: .tabPinned)
				return .merge(ids.flatMap { id in
					automations.map { start($0, on: id, state: &state) }
				})
			}

			Pullback(\.aiAutomation.run) { state, value in
				let (automationID, tabID) = value
				@SharedReader(.aiAutomations)
				var preferences
				guard let automation = preferences.active(for: .tabMenu).first(where: { $0.id == automationID })
				else { return .none }

				return start(automation, on: tabID, state: &state)
			}

			Pullback(\.aiAutomation.answered) { state, value in
				let (runID, answer) = value
				guard
					let run = state.aiAutomationRuns[id: runID],
					run.status == .running
				else { return .none }

				@SharedReader(.aiAutomations)
				var preferences
				guard
					let automation = preferences.automations.first(where: { $0.id == run.automationID }),
					preferences.isEnabled,
					automation.isEnabled
				else { return state.finish(runID, .stopped) }

				guard let title = AIAutomationAnswer.title(from: answer)
				else { return state.finish(runID, .failed) }

				let scope = AIAutomationScope(automation: automation, tabID: run.tabID, profileID: run.profileID)
				let change: AIAutomationScope.Change = switch automation.action {
				case .renameTab: .renameTab(run.tabID, title)
				}
				guard scope.permits(change, in: state.workspace)
				else { return state.finish(runID, .refused) }

				switch change {
				case let .renameTab(tabID, title):
					// The main window's sidebar renames it, as Rename… does, so ⌘Z there takes it back
					// and every window follows.
					let rename: Effect<Action> = .send(.main(.sidebar(.ui(.sidebar(.rename(.tab(tabID.rawValue), title))))))
					return .merge(rename, state.finish(runID, .renamed(title)))
				}
			}

			Pullback(\.aiAutomation.failed) { state, runID in
				guard state.aiAutomationRuns[id: runID]?.status == .running else { return .none }
				return state.finish(runID, .failed)
			}

			Pullback(\.aiAutomation.stop) { state, runID in
				guard state.aiAutomationRuns[id: runID]?.status == .running else { return .none }
				return .merge(.cancel(id: RunID(id: runID)), state.finish(runID, .stopped))
			}

			Pullback(\.aiAutomation.stopAll) { state in
				let running = state.aiAutomationRuns.filter { $0.status == .running }.map(\.id)
				return .merge(running.map { id in
					.merge(.cancel(id: RunID(id: id)), state.finish(id, .stopped))
				})
			}
		}

		WindowDelegate(\.runAutomation) { state, _, value in
			let (tabID, automationID) = value
			return .send(.aiAutomation(.run(automationID: automationID, tabID: tabID)))
		}

		Pullback(\.settings.aiCommandsPage.delegate) { _, delegate in
			switch delegate {
			case let .stopRun(id): .send(.aiAutomation(.stop(runID: id)))
			case .automationsTurnedOff: .send(.aiAutomation(.stopAll))
			}
		}
	}

	/// Starts `automation` on the tab: one run, listed in Activity, asking the profile's assistant.
	/// Nothing starts for a tab that's gone, or while the same automation still runs on it.
	private func start(
		_ automation: AIAutomation,
		on tabID: BrowserCore.Tab.ID,
		state: inout State
	) -> Effect<Action> {
		guard
			let tab = state.workspace.tabs[id: tabID],
			state.workspace.profiles[id: tab.profileID] != nil,
			!state.aiAutomationRuns.contains(where: {
				$0.tabID == tabID && $0.automationID == automation.id && $0.status == .running
			})
		else { return .none }

		let page = state.main.chatAttachment(tab)
		guard ["http", "https"].contains(URL(string: page.url)?.scheme?.lowercased() ?? "")
		else { return .none }

		let run = AIAutomationRun(
			id: uuid(),
			automationID: automation.id,
			tabID: tabID,
			profileID: tab.profileID,
			tabTitle: page.title,
			startedAt: now
		)
		state.record(run)
		guard providers.isEnabled else { return .send(.aiAutomation(.failed(runID: run.id))) }

		let request = AgentTurnRequest(
			profileID: tab.profileID,
			conversationID: .init(rawValue: run.id),
			prompt: automation.prompt,
			attachments: [.tabs([page])],
			effort: .low,
			browserAccess: nil
		)
		return .run { [providers, conversations] send in
			let settings = try? await conversations.settings(request.profileID)
			var request = request
			request.modelID = settings?.modelID
			let client = providers[settings?.provider ?? providers.defaultProvider]
			var answer = ""
			var transcript: String?
			do {
				for try await event in client.send(request) {
					switch event {
					case let .started(resumeToken, _):
						// Noted like an ephemeral chat's, so the quit sweep discards it if this can't.
						transcript = resumeToken
						try? await conversations.rememberTranscript(resumeToken, request.profileID)
					case let .text(text): answer += text
					default: break
					}
				}
				await send(.aiAutomation(.answered(runID: run.id, answer)))
			} catch {
				await send(.aiAutomation(.failed(runID: run.id)))
			}

			// Nothing of the run stays with the provider.
			if let transcript { try? await client.discard(transcript) }
		}
		.cancellable(id: RunID(id: run.id), cancelInFlight: true)
	}
}

extension AppFeature.State {
	/// Lists `run` first in Activity, keeping the newest ``AIAutomationRun/historyLimit``.
	fileprivate mutating func record(_ run: AIAutomationRun) {
		aiAutomationRuns.insert(run, at: 0)
		while aiAutomationRuns.count > AIAutomationRun.historyLimit, let last = aiAutomationRuns.last {
			aiAutomationRuns.remove(id: last.id)
		}
		settings.aiCommandsPage.activity = Array(aiAutomationRuns)
	}

	fileprivate mutating func finish(
		_ runID: UUID,
		_ status: AIAutomationRun.Status
	) -> Effect<AppFeature.Action> {
		aiAutomationRuns[id: runID]?.status = status
		settings.aiCommandsPage.activity = Array(aiAutomationRuns)
		return .none
	}
}
