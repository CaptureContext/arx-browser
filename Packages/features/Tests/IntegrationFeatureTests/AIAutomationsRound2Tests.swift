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

/// DEV-1518 end to end through AppFeature: `{selection}` attaches the page's selection, an AI
/// command's keys run it in the window, more triggers (a Favorite, a page loaded on a site, a
/// finished download) and actions (move to a place, a notification), and Ask Before Applying.
@Suite(.dependencies)
@MainActor
internal struct AIAutomationsRound2Tests {
	private let profileID: Profile.ID = .init(rawValue: UUID(0))
	private let otherProfileID: Profile.ID = .init(rawValue: UUID(9))
	private let spaceID: Space.ID = .init(rawValue: UUID(1))
	private let readingSpaceID: Space.ID = .init(rawValue: UUID(2))
	private let otherSpaceID: Space.ID = .init(rawValue: UUID(8))
	private let folderID: Folder.ID = .init(rawValue: UUID(5))
	private let tab: BrowserCore.Tab = .init(
		id: .init(rawValue: UUID(3)),
		profileID: .init(rawValue: UUID(0)),
		restoration: .init(title: "Pull requests · arx-browser", url: URL(string: "https://github.com/pulls")!)
	)

	private var page: AgentContextAttachment.Tab {
		.init(title: tab.restoration.title, url: "https://github.com/pulls")
	}

	// MARK: - Selection

	@Test
	internal func aCommandNamingTheSelectionAttachesIt() async throws {
		let store = makeStore(answer: "Done.", selection: "Ein ausgewählter Satz.")
		let command = AICommand(id: UUID(70), name: "Translate", prompt: "Translate {selection} into English")
		setCommands([command])

		await store.send(.main(.delegate(.runAICommand(.custom(command.id), profileID)))).finish()

		expectNoDifference(
			firstPrompt(in: store),
			.init(
				text: "Translate the attached selected text into English",
				attachments: [.tabs([page]), .selection(text: "Ein ausgewählter Satz.", url: page.url)]
			)
		)
	}

	@Test
	internal func withNoSelectionToReadTheCommandNamesIt() async throws {
		let store = makeStore(answer: "Done.", selection: nil)
		let command = AICommand(id: UUID(70), name: "Translate", prompt: "Translate {selection} into English")
		setCommands([command])

		await store.send(.main(.delegate(.runAICommand(.custom(command.id), profileID)))).finish()

		expectNoDifference(
			firstPrompt(in: store),
			.init(text: "Translate the text selected on this page into English", attachments: [.tabs([page])])
		)
	}

	@Test
	internal func onlyACommandNamingTheSelectionReadsIt() async throws {
		let reads = LockIsolated(0)
		let store = makeStore(answer: "Done.", selection: "words", selectionReads: reads)
		setCommands([AICommand(id: UUID(70), name: "Checklist", prompt: "Make {page} a checklist")])

		await store.send(.main(.delegate(.runAICommand(.builtIn(.explain), profileID)))).finish()
		await store.send(.main(.delegate(.runAICommand(.custom(UUID(70)), profileID)))).finish()

		#expect(reads.value == 0)
	}

	// MARK: - Shortcuts

	@Test
	internal func anAICommandsKeysRunItInTheWindow() async throws {
		let store = makeStore(answer: "A summary.")

		await store.send(.chat(.runAICommand(.builtIn(.summarize), windowID: store.main.id))).finish()

		#expect(store.main.isChatOpen)
		let expected = try #require(ChatSuggestion.make(.summarize, for: page))
		expectNoDifference(firstPrompt(in: store)?.text, expected.prompt)
	}

	@Test
	internal func aRemovedCommandsKeysRunNothing() async throws {
		let store = makeStore(answer: "A summary.")

		await store.send(.chat(.runAICommand(.custom(UUID(77)), windowID: store.main.id))).finish()

		#expect(!store.main.isChatOpen)
		#expect(firstPrompt(in: store) == nil)
	}

	@Test
	internal func theCommandBarShowsAnAICommandsKeys() {
		let keys = BrowserCore.KeyboardShortcut(key: "1", modifiers: [.command, .option, .control])
		@Shared(.aiCommandShortcuts)
		var shortcuts
		$shortcuts.withLock { $0 = [.init(command: .builtIn(.takeaways), shortcut: keys)] }

		let state = AppFeature.State(main: makeMain())
		let row = state.main.aiCommandCandidates.first { $0.presentation.id == AICommandReference.builtIn(.takeaways).id }
		#expect(row?.presentation.shortcut == keys.display)
	}

	// MARK: - Triggers and actions

	@Test
	internal func makingATabAFavoriteRunsItsAutomation() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "GitHub PRs", requests: requests)
		addAutomation(.init(id: UUID(60), name: "Favorites", trigger: .tabFavorited, isEnabled: true))

		await store.send(.main(.sidebar(.ui(.sidebar(.move(.tab(tab.id.rawValue), .favoritesRoot)))))).finish()

		#expect(store.workspace.tabLocations[tab.id] == .favorite(profileID))
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.renamed("GitHub PRs")])
	}

	@Test
	internal func aPageLoadedOnItsSiteRunsOncePerAddress() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "GitHub PRs", requests: requests)
		addAutomation(.init(id: UUID(61), name: "GitHub", trigger: .pageLoaded, isEnabled: true, site: "github.com"))

		await load(tab.restoration.url, in: store)
		await load(tab.restoration.url, in: store)

		expectNoDifference(store.aiAutomationRuns.map(\.status), [.renamed("GitHub PRs")])
		#expect(requests.value.count == 1)
	}

	@Test
	internal func aPageOnAnotherSiteRunsNothing() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "Title", requests: requests)
		addAutomation(.init(id: UUID(61), name: "GitLab", trigger: .pageLoaded, isEnabled: true, site: "gitlab.com"))

		await load(tab.restoration.url, in: store)

		#expect(requests.value.isEmpty)
	}

	@Test
	internal func aTabMovesToThePlaceTheAssistantNames() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let store = makeStore(answer: "- Work › Code review", requests: requests)
		addAutomation(.init(id: UUID(62), name: "File it", trigger: .tabMenu, action: .moveTab, isEnabled: true))

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), UUID(62))))))).finish()

		#expect(store.workspace.tabLocations[tab.id] == .pinned(spaceID, folder: folderID))
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.moved("Work › Code review")])

		// It was offered its own profile's places only.
		let prompt = try #require(requests.value.first?.prompt)
		#expect(prompt.contains("- Work › Code review"))
		#expect(prompt.contains("- Reading"))
		#expect(!prompt.contains("Elsewhere"))
	}

	@Test
	internal func aPlaceNotOfferedMovesNothing() async throws {
		let store = makeStore(answer: "Elsewhere")
		addAutomation(.init(id: UUID(62), name: "File it", trigger: .tabMenu, action: .moveTab, isEnabled: true))

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), UUID(62))))))).finish()

		#expect(store.workspace.tabLocations[tab.id] == .unpinned(spaceID))
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.refused])
	}

	@Test
	internal func aFinishedDownloadShowsANote() async throws {
		let requests = LockIsolated<[AgentTurnRequest]>([])
		let notices = LockIsolated<[AIAutomationNotice]>([])
		let store = makeStore(answer: "The quarterly report as a PDF.", requests: requests, notices: notices)
		addAutomation(.init(id: UUID(63), name: "Downloads", trigger: .downloadFinished, action: .notify, isEnabled: true))

		let earlier = download("earlier", status: .complete)
		await store.send(.downloads(.event(.queueChanged(.init(downloads: [earlier, download("report", status: .inProgress)]))))).finish()
		await store.send(.downloads(.event(.queueChanged(.init(downloads: [earlier, download("report", status: .complete)]))))).finish()

		// Only the one that finished now, with its address cut before the query.
		expectNoDifference(requests.value.map(\.attachments), [[.tabs([.init(title: "report.pdf", url: "https://files.example/report.pdf")])]])
		expectNoDifference(notices.value.map(\.body), ["The quarterly report as a PDF"])
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.notified("The quarterly report as a PDF")])
	}

	// MARK: - Ask Before Applying

	@Test
	internal func askingFirstWaitsForApply() async throws {
		let store = makeStore(answer: "GitHub PRs")
		addAutomation(.init(id: UUID(64), name: "Rename", trigger: .tabMenu, isEnabled: true, asksFirst: true))

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), UUID(64))))))).finish()

		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
		let run = try #require(store.aiAutomationRuns.first)
		#expect(run.status == .suggested(.init(change: .renameTab(tab.id, "GitHub PRs"), label: "GitHub PRs")))

		await store.send(.settings(.aiCommandsPage(.ui(.applySuggestion(run.id))))).finish()

		expectNoDifference(store.workspace.tabs[id: tab.id]?.customTitle, "GitHub PRs")
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.renamed("GitHub PRs")])
	}

	@Test
	internal func aDismissedSuggestionChangesNothing() async throws {
		let store = makeStore(answer: "GitHub PRs")
		addAutomation(.init(id: UUID(64), name: "Rename", trigger: .tabMenu, isEnabled: true, asksFirst: true))

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), UUID(64))))))).finish()
		let run = try #require(store.aiAutomationRuns.first)
		await store.send(.settings(.aiCommandsPage(.ui(.dismissSuggestion(run.id))))).finish()
		await store.send(.settings(.aiCommandsPage(.ui(.applySuggestion(run.id))))).finish()

		#expect(store.workspace.tabs[id: tab.id]?.customTitle == nil)
		expectNoDifference(store.aiAutomationRuns.map(\.status), [.dismissed])
	}

	@Test
	internal func aSuggestionForATabThatsGoneIsRefused() async throws {
		let store = makeStore(answer: "GitHub PRs")
		addAutomation(.init(id: UUID(64), name: "Rename", trigger: .tabMenu, isEnabled: true, asksFirst: true))

		await store.send(.main(.sidebar(.ui(.sidebar(.runAutomation(.tab(tab.id.rawValue), UUID(64))))))).finish()
		let run = try #require(store.aiAutomationRuns.first)
		await store.send(.main(.sidebar(.ui(.sidebar(.close(.tab(tab.id.rawValue))))))).finish()
		#expect(store.workspace.tabs[id: tab.id] == nil)
		await store.send(.settings(.aiCommandsPage(.ui(.applySuggestion(run.id))))).finish()

		expectNoDifference(store.aiAutomationRuns.map(\.status), [.refused])
	}

	// MARK: - Fixtures

	private struct Prompt: Equatable {
		var text: String
		var attachments: [AgentContextAttachment]
	}

	private func setCommands(_ list: [AICommand]) {
		@Shared(.aiCommands)
		var commands
		$commands.withLock { $0 = list }
	}

	private func addAutomation(_ automation: AIAutomation) {
		@Shared(.aiAutomations)
		var preferences
		$preferences.withLock { preferences in
			preferences.isEnabled = true
			preferences.automations.append(automation)
		}
	}

	private func load(
		_ url: URL,
		in store: StoreOf<AppFeature>
	) async {
		await store.send(.main(.viewer(.item(.delegate(.navigation(tab.id, .init(url: url, title: "", isLoading: true))))))).finish()
		await store.send(.main(.viewer(.item(.delegate(.navigation(tab.id, .init(url: url, title: tab.restoration.title))))))).finish()
	}

	private func download(
		_ name: String,
		status: BrowserDownload.Status
	) -> BrowserDownload {
		.init(
			id: .init(profileID: profileID, guid: name),
			profileName: "Default",
			url: URL(string: "https://files.example/\(name).pdf?token=secret#part"),
			filename: "\(name).pdf",
			status: status,
			startedAt: Date(timeIntervalSince1970: 1_800_000_000)
		)
	}

	private func firstPrompt(in store: StoreOf<AppFeature>) -> Prompt? {
		guard
			let chat = store.chats[id: profileID],
			let id = chat.surfaces[.window(store.main.id)]?.selectedID,
			let message = chat.conversations[id: id]?.messages.first
		else { return nil }

		return .init(text: message.text, attachments: message.attachments)
	}

	private func makeMain() -> MainFeature.State {
		let organization: BrowserOrganization = .init(
			profiles: [.init(id: profileID, name: "Default"), .init(id: otherProfileID, name: "Other")],
			spaces: [
				.init(
					id: spaceID,
					profileID: profileID,
					name: "Work",
					savedItems: [.folder(folderID)],
					unpinnedTabs: [tab.id],
					selectedTabID: tab.id
				),
				.init(id: readingSpaceID, profileID: profileID, name: "Reading"),
				.init(id: otherSpaceID, profileID: otherProfileID, name: "Elsewhere"),
			],
			folders: [.init(id: folderID, spaceID: spaceID, name: "Code review")],
			tabs: [tab]
		)
		var main = MainFeature.State(organization: organization, spaceID: spaceID)
		main.viewer.item = .init(
			tab: tab,
			navigation: .init(url: tab.restoration.url, title: tab.restoration.title)
		)
		return main
	}

	private func makeStore(
		answer: String,
		requests: LockIsolated<[AgentTurnRequest]> = .init([]),
		selection: String? = nil,
		selectionReads: LockIsolated<Int> = .init(0),
		notices: LockIsolated<[AIAutomationNotice]> = .init([])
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
			$0.browserEngine.pageSelection = { _ in
				selectionReads.withValue { $0 += 1 }
				return selection
			}
			$0.aiAutomationNotifier = .init { notice in notices.withValue { $0.append(notice) } }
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
