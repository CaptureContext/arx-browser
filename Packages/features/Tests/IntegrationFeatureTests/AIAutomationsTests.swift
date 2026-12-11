import AgentClient
import AppFeature
import AppUI
import BrowserCore
import BrowserWorkspaceClient
import ChatFeature
import CustomDump
import Foundation
import MainFeature
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1512 and DEV-1513 end to end through AppFeature: an AI command from the command bar sends
/// its prompt with the window's page to the chat the window shows, and automations rename a tab
/// from the assistant's answer when it's pinned or picked in its menu: off by default, never more
/// than their scope, and stoppable.
@Suite(.dependencies)
@MainActor
internal struct AIAutomationsTests {
	private let profileID: Profile.ID = .init(rawValue: UUID(0))
	private let spaceID: Space.ID = .init(rawValue: UUID(1))
	private let tab: BrowserCore.Tab = .init(
		id: .init(rawValue: UUID(3)),
		profileID: .init(rawValue: UUID(0)),
		restoration: .init(title: "Pull requests · arx-browser", url: URL(string: "https://github.com/pulls")!)
	)
	private let otherTab: BrowserCore.Tab = .init(
		id: .init(rawValue: UUID(4)),
		profileID: .init(rawValue: UUID(0)),
		restoration: .init(title: "Other", url: URL(string: "https://other.example/")!)
	)

	private var pinnedAutomation: UUID { AIAutomation.defaults[0].id }
	private var menuAutomation: UUID { AIAutomation.defaults[1].id }

	// MARK: - Automations

	@Test
	internal func pinningRunsNothingWhileAutomationsAreOff() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "GitHub PRs", requests: requests)

		await pin(tab, in: store)

		#expect(store.aiAutomationRuns.isEmpty)
		#expect(requests.value.isEmpty)
		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
	}

	@Test
	internal func anAutomationNeedsItsOwnSwitchAndTheSwitchForAll() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "GitHub PRs", requests: requests)

		// Allowed, but the automation itself is off.
		setAutomations(allowed: true, enabled: [])
		await pin(tab, in: store)
		#expect(requests.value.isEmpty)

		// On, but automations aren't allowed.
		setAutomations(allowed: false, enabled: [pinnedAutomation])
		await pin(otherTab, in: store)
		#expect(requests.value.isEmpty)
		#expect(store.aiAutomationRuns.isEmpty)
	}

	@Test
	internal func pinningATabRenamesItFromTheAssistantsAnswer() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "**Title:** “GitHub PRs”\nSome reasoning the model added.", requests: requests)
		setAutomations(allowed: true, enabled: [pinnedAutomation])

		await pin(tab, in: store)

		expectNoDifference(store.workspace.tabs[id: tab.id]?.customTitle, "GitHub PRs")
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.renamed("GitHub PRs")])
		expectNoDifference(store.settings.aiCommandsPage.activity.map(\.status), [.renamed("GitHub PRs")])

		// The assistant got the tab's title and address only, no page text and no browser tools.
		let request = try #require(requests.value.first)
		expectNoDifference(request.attachments, [.tabs([.init(title: tab.restoration.title, url: "https://github.com/pulls")])])
		#expect(request.browserAccess == nil)
		#expect(request.profileID == profileID)
	}

	@Test
	internal func theTabMenuRunsItsAutomationOnThatTab() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "Pull Requests", requests: requests)
		setAutomations(allowed: true, enabled: [menuAutomation])

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(otherTab.id.rawValue), menuAutomation))))))
			.finish()

		expectNoDifference(store.workspace.tabs[id: otherTab.id]?.customTitle, "Pull Requests")
		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
	}

	@Test
	internal func theTabMenuDoesntRunAnAutomationThatsOff() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "Pull Requests", requests: requests)
		setAutomations(allowed: true, enabled: [pinnedAutomation])

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), menuAutomation))))))
			.finish()

		#expect(requests.value.isEmpty)
		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
	}

	@Test
	internal func anAnswerWithNoTitleChangesNothing() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "\n  \n", requests: requests)
		setAutomations(allowed: true, enabled: [pinnedAutomation])

		await pin(tab, in: store)

		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.failed])
	}

	@Test
	internal func stopEndsARunBeforeItChangesTheTab() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: nil, requests: requests)
		setAutomations(allowed: true, enabled: [menuAutomation])

		let task = store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), menuAutomation))))))
		try await waitUntil { store.aiAutomationRuns.first?.status == .running && !requests.value.isEmpty }
		let runID = try #require(store.aiAutomationRuns.first?.id)

		await store.send(.settings(.aiCommandsPage(.ui(.stopRun(runID))))).finish()
		await task.finish()

		expectNoDifference(store.aiAutomationRuns.map(\.status), [.stopped])
		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
	}

	@Test
	internal func turningAutomationsOffStopsEveryRun() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: nil, requests: requests)
		setAutomations(allowed: true, enabled: [menuAutomation])

		let task = store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), menuAutomation))))))
		try await waitUntil { store.aiAutomationRuns.first?.status == .running && !requests.value.isEmpty }

		await store.send(.settings(.aiCommandsPage(.ui(.automationsAllowed(false))))).finish()
		await task.finish()

		expectNoDifference(store.aiAutomationRuns.map(\.status), [.stopped])
	}

	// MARK: - AI commands

	@Test
	internal func anAICommandAsksTheWindowsChatAboutItsPage() async throws {
		let store = makeStore(answer: "A summary.", requests: .init([]))
		let surfaceID: ChatSurfaceID = .window(store.main.id)

		await store.send(.main(.delegate(.runAICommand(.builtIn(.summarize), profileID)))).finish()

		let page: AgentContextAttachment.Tab = .init(title: tab.restoration.title, url: "https://github.com/pulls")
		let expected = try #require(ChatSuggestion.make(.summarize, for: page))
		expectNoDifference(firstPrompt(on: surfaceID, in: store), .init(text: expected.prompt, attachments: [.tabs([page])]))
	}

	@Test
	internal func aCustomCommandFillsInItsPlaceholders() async throws {
		let store = makeStore(answer: "Done.", requests: .init([]))
		let surfaceID: ChatSurfaceID = .window(store.main.id)
		let command = AICommand(id: UUID(70), name: "Checklist", prompt: "Make {page} at {url} a checklist")
		@Shared(.aiCommands)
		var commands
		$commands.withLock { $0 = [command] }

		await store.send(.main(.delegate(.runAICommand(.custom(command.id), profileID)))).finish()

		expectNoDifference(
			firstPrompt(on: surfaceID, in: store)?.text,
			"Make Pull requests · arx-browser at https://github.com/pulls a checklist"
		)
	}

	@Test
	internal func anAICommandForAnotherProfileSendsNothing() async throws {
		let store = makeStore(answer: "A summary.", requests: .init([]))
		let other: Profile.ID = .init(rawValue: UUID(9))

		await store.send(.main(.delegate(.runAICommand(.builtIn(.summarize), other)))).finish()

		#expect(store.chats[id: other]?.conversations.isEmpty ?? true)
		#expect(store.chats[id: profileID]?.conversations.isEmpty ?? true)
	}

	@Test
	internal func theCommandBarListsAICommandsOverAWebPage() {
		let state = AppFeature.State(main: makeMain())
		expectNoDifference(
			state.main.aiCommandCandidates.map(\.intent),
			BuiltInAICommand.allCases.map { .runAICommand(.builtIn($0)) }
		)
	}

	// MARK: - Fixtures

	private struct Prompt: Equatable {
		var text: String
		var attachments: [AgentContextAttachment]
	}

	private func setAutomations(
		allowed: Bool,
		enabled: Set<UUID>
	) {
		@Shared(.aiAutomations)
		var preferences
		$preferences.withLock { preferences in
			preferences.isEnabled = allowed
			for index in preferences.automations.indices {
				preferences.automations[index].isEnabled = enabled.contains(preferences.automations[index].id)
			}
		}
	}

	private func pin(
		_ tab: BrowserCore.Tab,
		in store: StoreOf<AppFeature>
	) async {
		await store.send(.main(.sidebar(.ui(.sidebar(.setPinned([.tab(tab.id.rawValue)], true)))))).finish()
		#expect(store.workspace.tabLocations[tab.id] == .pinned(spaceID, folder: nil))
	}

	private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
		for _ in 0 ..< 200 where !condition() {
			await Task.yield()
			try await Task.sleep(for: .milliseconds(5))
		}
		#expect(condition())
	}

	private func firstPrompt(
		on surfaceID: ChatSurfaceID,
		in store: StoreOf<AppFeature>
	) -> Prompt? {
		guard
			let chat = store.chats[id: profileID],
			let id = chat.surfaces[surfaceID]?.selectedID,
			let message = chat.conversations[id: id]?.messages.first
		else { return nil }

		return .init(text: message.text, attachments: message.attachments)
	}

	private func makeMain() -> MainFeature.State {
		let organization: BrowserOrganization = .init(
			profiles: [.init(id: profileID, name: "Default"), .init(id: .init(rawValue: UUID(9)), name: "Other")],
			spaces: [
				.init(
					id: spaceID,
					profileID: profileID,
					name: "Work",
					unpinnedTabs: [tab.id, otherTab.id],
					selectedTabID: tab.id
				),
			],
			tabs: [tab, otherTab]
		)
		var main = MainFeature.State(organization: organization, spaceID: spaceID)
		main.viewer.item = .init(
			tab: tab,
			navigation: .init(url: tab.restoration.url, title: tab.restoration.title)
		)
		return main
	}

	/// `answer` nil: the assistant never answers, until the run is stopped.
	private func makeStore(
		answer: String?,
		requests: LockIsolated<[AgentTurnRequest]>
	) -> StoreOf<AppFeature> {
		Store(initialState: AppFeature.State(main: makeMain())) {
			AppFeature()
		} withDependencies: {
			$0.continuousClock = EndingClock()
			let next: LockIsolated<Int> = .init(1_000)
			$0.uuid = .init {
				next.withValue { value in
					value += 1
					return UUID(value)
				}
			}
			$0.date = .constant(Date(timeIntervalSince1970: 1_800_000_000))
			$0.browserEngine.open = { _ in }
			$0.agentProviders = .init(
				clients: [
					.init(
						provider: .claude,
						account: { .init(provider: .claude, status: .signedIn(.init(id: "test"))) },
						models: { [] },
						send: { request in
							requests.withValue { $0.append(request) }
							return AsyncThrowingStream { continuation in
								continuation.yield(.started(resumeToken: "token", modelID: nil))
								guard let answer else { return }
								continuation.yield(.text(answer))
								continuation.finish()
							}
						},
						discard: { _ in }
					),
				],
				isEnabled: true
			)
			$0.agentConversations = .init(
				list: { _ in [] },
				save: { _ in },
				delete: { _, _ in },
				deleteProfile: { _ in },
				settings: { _ in .init(provider: .claude, retention: .ephemeral) },
				setSettings: { _, _ in },
				rememberTranscript: { _, _ in },
				forgetTranscript: { _, _ in },
				rememberedTranscripts: { _ in [] },
				clearTurns: { _, _ in }
			)
			$0.agentBrowserAccess = .embedded(.init())
		}
	}
}
