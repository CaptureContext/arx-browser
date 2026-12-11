import AgentClient
import AppUI
import BrowserCore
import BrowserWorkspaceClient
import ChatFeature
import Foundation
import MainFeature
import SettingsFeature
import UserNotifications
import _ComposableArchitecture

@CasePathable
public enum AIAutomationAction: Sendable {
	/// Tabs that became pinned tabs in one organization change.
	case tabsPinned([BrowserCore.Tab.ID])

	/// Tabs that became Favorites in one organization change (DEV-1518).
	case tabsFavorited([BrowserCore.Tab.ID])

	/// A tab's page finished loading at this address (DEV-1518).
	case pageLoaded(BrowserCore.Tab.ID, URL)

	/// Downloads that finished since the last queue (DEV-1518).
	case downloadsFinished([BrowserDownload])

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

	/// Apply on a suggestion in Activity (DEV-1518).
	case applySuggestion(runID: UUID)

	/// Dismiss on a suggestion in Activity (DEV-1518).
	case dismissSuggestion(runID: UUID)
}

/// AI automations (DEV-1513, DEV-1518): something happens to a tab (it's pinned, made a Favorite,
/// a page on a chosen site finishes loading, or the person picks an automation in its menu) or a
/// download finishes, and the profile's assistant is asked about it; its answer is applied by
/// Arx, never by the assistant.
///
/// What a run may do follows the agents' permission model (`AIAutomationScope`): the run holds
/// the capabilities its trigger and action need (`read` and `organize` to rename or move a tab,
/// `downloads` to read a finished download) for its one tab, applied as a "destructive only"
/// approval policy would, so a change the person can undo and nothing more. With Ask Before
/// Applying the policy is "always ask", and the change waits in Activity as a suggestion. The
/// assistant gets the tab's title and address (a download's file name and where it came from) as
/// untrusted context, no page text and no browser tools (`browserAccess: nil`), and its answer
/// only ever becomes a value: a short title, one of the places it was offered, or a one-line note.
/// The provider's transcript is discarded once the run ends. Settings' Activity lists each run,
/// and Stop or turning automations off cancels the ones still running.
@Reducer
internal struct AIAutomations {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.agentProviders)
	private var providers

	@Dependency(\.agentConversations)
	private var conversations

	@Dependency(\.aiAutomationNotifier)
	private var notifier

	@Dependency(\.uuid)
	private var uuid

	@Dependency(\.date.now)
	private var now

	private struct RunID: Hashable, Sendable {
		var id: UUID
	}

	/// What a run is about.
	private enum Subject {
		case tab(BrowserCore.Tab.ID)
		case download(BrowserDownload)
	}

	internal var body: some ReducerOf<Self> {
		CombineReducers(filter: \.aiAutomation) {
			Pullback(\.aiAutomation.tabsPinned) { state, ids in
				@SharedReader(.aiAutomations)
				var preferences
				let automations = preferences.active(for: .tabPinned)
				return .merge(ids.flatMap { id in
					automations.map { start($0, on: .tab(id), state: &state) }
				})
			}

			Pullback(\.aiAutomation.tabsFavorited) { state, ids in
				@SharedReader(.aiAutomations)
				var preferences
				let automations = preferences.active(for: .tabFavorited)
				return .merge(ids.flatMap { id in
					automations.map { start($0, on: .tab(id), state: &state) }
				})
			}

			Pullback(\.aiAutomation.pageLoaded) { state, value in
				let (tabID, url) = value
				@SharedReader(.aiAutomations)
				var preferences
				let automations = preferences.active(forPageAt: url).filter { automation in
					// Once per address: a reload or a page that finishes loading again doesn't ask again.
					!state.aiAutomationRuns.contains {
						$0.automationID == automation.id && $0.tabID == tabID && $0.url == url.absoluteString
					}
				}
				return .merge(automations.map { start($0, on: .tab(tabID), state: &state) })
			}

			Pullback(\.aiAutomation.downloadsFinished) { state, downloads in
				@SharedReader(.aiAutomations)
				var preferences
				let automations = preferences.active(for: .downloadFinished)
				return .merge(downloads.flatMap { download in
					automations.map { start($0, on: .download(download), state: &state) }
				})
			}

			Pullback(\.aiAutomation.run) { state, value in
				let (automationID, tabID) = value
				@SharedReader(.aiAutomations)
				var preferences
				guard let automation = preferences.active(for: .tabMenu).first(where: { $0.id == automationID })
				else { return .none }

				return start(automation, on: .tab(tabID), state: &state)
			}

			Pullback(\.aiAutomation.answered) { state, value in
				let (runID, answer) = value
				guard
					let run = state.aiAutomationRuns[id: runID],
					run.status == .running
				else { return .none }

				guard let automation = state.enabledAutomation(run.automationID)
				else { return state.finish(runID, .stopped) }

				let change: AIAutomationScope.Change
				switch automation.action {
				case .renameTab:
					guard let tabID = run.tabID, let title = AIAutomationAnswer.title(from: answer)
					else { return state.finish(runID, .failed) }

					change = .renameTab(tabID, title)

				case .moveTab:
					guard let tabID = run.tabID else { return state.finish(runID, .failed) }

					// Only a place it was offered, of the tab's own profile, as the sidebar is now.
					let places = AIAutomationPlaces.places(for: run.profileID, in: state.workspace)
					guard let place = AIAutomationPlaces.place(from: answer, among: places)
					else { return state.finish(runID, .refused) }

					change = .moveTab(tabID, place)

				case .notify:
					guard let note = AIAutomationAnswer.note(from: answer)
					else { return state.finish(runID, .failed) }

					change = .notify(note)
				}

				let scope = AIAutomationScope(automation: automation, tabID: run.tabID, profileID: run.profileID)
				if scope.permits(change, in: state.workspace) {
					return state.apply(change, of: automation, for: runID, notifier: notifier)
				}

				// Ask Before Applying: the change waits in Activity for the person's yes.
				guard scope.asks(change, in: state.workspace), let label = state.label(for: change)
				else { return state.finish(runID, .refused) }

				return state.finish(runID, .suggested(.init(change: change, label: label)))
			}

			Pullback(\.aiAutomation.applySuggestion) { state, runID in
				guard
					let run = state.aiAutomationRuns[id: runID],
					case let .suggested(suggestion) = run.status
				else { return .none }

				// Looked at again: the tab, its profile or the place may have changed meanwhile.
				guard let automation = state.enabledAutomation(run.automationID)
				else { return state.finish(runID, .stopped) }

				let scope = AIAutomationScope(automation: automation, tabID: run.tabID, profileID: run.profileID)
				guard scope.covers(suggestion.change, in: state.workspace)
				else { return state.finish(runID, .refused) }

				return state.apply(suggestion.change, of: automation, for: runID, notifier: notifier)
			}

			Pullback(\.aiAutomation.dismissSuggestion) { state, runID in
				guard
					let run = state.aiAutomationRuns[id: runID],
					case .suggested = run.status
				else { return .none }

				return state.finish(runID, .dismissed)
			}

			Pullback(\.aiAutomation.failed) { state, runID in
				guard state.aiAutomationRuns[id: runID]?.status == .running else { return .none }
				return state.finish(runID, .failed)
			}

			Pullback(\.aiAutomation.stop) { state, runID in
				guard let status = state.aiAutomationRuns[id: runID]?.status else { return .none }

				switch status {
				case .running:
					return .merge(.cancel(id: RunID(id: runID)), state.finish(runID, .stopped))
				case .suggested:
					return state.finish(runID, .stopped)
				default:
					return .none
				}
			}

			Pullback(\.aiAutomation.stopAll) { state in
				let running = state.aiAutomationRuns.filter { $0.status == .running }.map(\.id)
				let waiting = state.aiAutomationRuns.filter {
					if case .suggested = $0.status { return true }
					return false
				}.map(\.id)
				return .merge(
					running.map { id in .merge(.cancel(id: RunID(id: id)), state.finish(id, .stopped)) }
					+ waiting.map { state.finish($0, .stopped) }
				)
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
			case let .applySuggestion(id): .send(.aiAutomation(.applySuggestion(runID: id)))
			case let .dismissSuggestion(id): .send(.aiAutomation(.dismissSuggestion(runID: id)))
			}
		}

		// Pages that finish loading, for "page finished loading" automations (DEV-1518). Only
		// followed while one would run.
		Reduce { state, action in
			guard let (tabID, navigation) = Self.navigation(action) else { return .none }

			@SharedReader(.aiAutomations)
			var preferences
			guard !preferences.active(for: .pageLoaded).isEmpty else {
				if !state.aiAutomationLoadingTabs.isEmpty { state.aiAutomationLoadingTabs = [] }
				return .none
			}

			if navigation.isLoading {
				state.aiAutomationLoadingTabs.insert(tabID)
				return .none
			}
			guard
				state.aiAutomationLoadingTabs.remove(tabID) != nil,
				navigation.errorCode == nil,
				!navigation.hasNoPage,
				let url = navigation.url,
				!preferences.active(forPageAt: url).isEmpty
			else { return .none }

			return .send(.aiAutomation(.pageLoaded(tabID, url)))
		}

		// Downloads that finish, for "a download finished" automations (DEV-1518). The first queue
		// only records what had finished before.
		Pullback(\.downloads.event.queueChanged) { state, queue in
			let complete = Set(queue.downloads.filter { $0.status == .complete }.map(\.id))
			guard let known = state.aiAutomationFinishedDownloads else {
				state.aiAutomationFinishedDownloads = complete
				return .none
			}

			let finished = queue.downloads.filter { $0.status == .complete && !known.contains($0.id) }
			state.aiAutomationFinishedDownloads = complete
			return finished.isEmpty ? .none : .send(.aiAutomation(.downloadsFinished(finished)))
		}
	}

	private static func navigation(_ action: Action) -> (BrowserCore.Tab.ID, BrowserNavigation)? {
		switch action {
		case let .main(.viewer(.item(.delegate(.navigation(tabID, navigation))))),
			let .main(.viewer(.panes(.element(_, .item(.delegate(.navigation(tabID, navigation))))))),
			let .windows(.element(_, .viewer(.item(.delegate(.navigation(tabID, navigation)))))),
			let .windows(.element(_, .viewer(.panes(.element(_, .item(.delegate(.navigation(tabID, navigation)))))))):
			(tabID, navigation)

		default:
			nil
		}
	}

	/// Starts `automation` on its subject: one run, listed in Activity, asking the profile's
	/// assistant. Nothing starts for a tab that's gone or off the web, a download of a profile
	/// that isn't loaded, or while the same automation still runs on the same tab.
	private func start(
		_ automation: AIAutomation,
		on subject: Subject,
		state: inout State
	) -> Effect<Action> {
		let profileID: Profile.ID
		let tabID: BrowserCore.Tab.ID?
		let page: AgentContextAttachment.Tab
		var places: [String] = []
		switch subject {
		case let .tab(id):
			guard
				automation.trigger.isAboutATab,
				let tab = state.workspace.tabs[id: id],
				state.workspace.profiles[id: tab.profileID] != nil,
				!state.aiAutomationRuns.contains(where: {
					$0.tabID == id && $0.automationID == automation.id && $0.status == .running
				})
			else { return .none }

			page = state.main.chatAttachment(tab)
			guard ["http", "https"].contains(URL(string: page.url)?.scheme?.lowercased() ?? "")
			else { return .none }

			if automation.action == .moveTab {
				places = AIAutomationPlaces.places(for: tab.profileID, in: state.workspace).map(\.name)
				guard !places.isEmpty else { return .none }
			}
			profileID = tab.profileID
			tabID = id

		case let .download(download):
			// Profiles are sandboxes: a private download, or one of a profile that's gone, runs nothing.
			guard
				!automation.trigger.isAboutATab,
				!download.isPrivate,
				state.workspace.profiles[id: download.id.profileID] != nil
			else { return .none }

			page = .init(title: download.filename, url: Self.source(of: download))
			profileID = download.id.profileID
			tabID = nil
		}

		let run = AIAutomationRun(
			id: uuid(),
			automationID: automation.id,
			tabID: tabID,
			profileID: profileID,
			tabTitle: page.title,
			url: page.url,
			startedAt: now
		)
		state.record(run)
		guard providers.isEnabled else { return .send(.aiAutomation(.failed(runID: run.id))) }

		let request = AgentTurnRequest(
			profileID: profileID,
			conversationID: .init(rawValue: run.id),
			prompt: automation.prompt(places: places),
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

	/// Where a download came from, without its query or fragment, which can hold a signed token.
	private static func source(of download: BrowserDownload) -> String {
		guard
			let url = download.url,
			var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
		else { return "" }

		components.user = nil
		components.password = nil
		components.query = nil
		components.fragment = nil
		return components.url?.absoluteString ?? ""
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

	/// The automation, while it and automations as a whole are on.
	fileprivate func enabledAutomation(_ id: UUID) -> AIAutomation? {
		@SharedReader(.aiAutomations)
		var preferences
		guard
			preferences.isEnabled,
			let automation = preferences.automations.first(where: { $0.id == id }),
			automation.isEnabled
		else { return nil }

		return automation
	}

	/// What Activity calls a change: the new title, the place's name or the note.
	fileprivate func label(for change: AIAutomationScope.Change) -> String? {
		switch change {
		case let .renameTab(_, title): title
		case let .moveTab(_, place): AIAutomationPlaces.name(of: place, in: workspace)
		case let .notify(note): note
		}
	}

	/// Makes a change already checked against the run's scope.
	fileprivate mutating func apply(
		_ change: AIAutomationScope.Change,
		of automation: AIAutomation,
		for runID: UUID,
		notifier: AIAutomationNotifier
	) -> Effect<AppFeature.Action> {
		switch change {
		case let .renameTab(tabID, title):
			// The main window's sidebar renames it, as Rename… does, so ⌘Z there takes it back
			// and every window follows.
			let rename: Effect<AppFeature.Action> = .send(.main(.sidebar(.ui(.sidebar(.rename(.tab(tabID.rawValue), title))))))
			return .merge(rename, finish(runID, .renamed(title)))

		case let .moveTab(tabID, place):
			let name = AIAutomationPlaces.name(of: place, in: workspace) ?? ""

			// The main window moves it as Move To… does, in one step ⌘Z takes back.
			let move: Effect<AppFeature.Action> = .send(.main(.transfer(.transferTabs(
				[.tab(tabID.rawValue)],
				place.folderID.map { .inside(.folder($0.rawValue)) },
				place.spaceID
			))))
			return .merge(move, finish(runID, .moved(name)))

		case let .notify(note):
			let title = automation.displayName
			let identifier = "arx-automation-\(runID.uuidString.lowercased())"
			let post: Effect<AppFeature.Action> = .run { _ in
				await notifier.post(.init(identifier: identifier, title: title, body: note))
			}
			return .merge(post, finish(runID, .notified(note)))
		}
	}
}

/// A notification an automation shows (DEV-1518).
public struct AIAutomationNotice: Equatable, Sendable {
	public var identifier: String
	public var title: String
	public var body: String

	public init(
		identifier: String,
		title: String,
		body: String
	) {
		self.identifier = identifier
		self.title = title
		self.body = body
	}
}

/// Notification Center, for automations that show a note (DEV-1518).
public struct AIAutomationNotifier: Sendable {
	public var post: @Sendable (AIAutomationNotice) async -> Void

	public init(post: @escaping @Sendable (AIAutomationNotice) async -> Void) {
		self.post = post
	}
}

extension AIAutomationNotifier: DependencyKey {
	public static var liveValue: Self {
		.init { notice in await AIAutomationNotifications.post(notice) }
	}

	public static var testValue: Self {
		.init(post: unimplemented("AIAutomationNotifier.post"))
	}
}

extension DependencyValues {
	public var aiAutomationNotifier: AIAutomationNotifier {
		get { self[AIAutomationNotifier.self] }
		set { self[AIAutomationNotifier.self] = newValue }
	}
}

/// Posts through Arx's own process, as an agent's requests for the person do. It asks for
/// permission the first time; denied, nothing shows.
private enum AIAutomationNotifications {
	@MainActor
	static func post(_ notice: AIAutomationNotice) async {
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
		content.body = notice.body
		content.threadIdentifier = "arx-ai-automations"
		try? await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
	}
}
