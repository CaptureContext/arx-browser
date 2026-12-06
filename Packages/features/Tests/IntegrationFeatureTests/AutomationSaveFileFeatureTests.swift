import AgentClient
import BrowserAutomationClient
import BrowserCore
import ChatFeature
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1461: `browser_save_file` writes a text file, or the assistant's chat as Markdown, to a
/// folder the person allows, under the client's saveFiles grant and its scope.
@Suite(.dependencies, .serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct AutomationSaveFileFeatureTests {
	@Test
	internal func withoutTheGrantNothingIsWritten() async throws {
		let fixture = SaveFileFixture(grant: false)
		await fixture.send(fixture.request(.text("hello"))).finish()

		expectNoDifference(fixture.responses, [.failure(.denied)])
		expectNoDifference(fixture.files(in: .downloads), [])
		expectNoDifference(fixture.files(in: .temporary), [])
	}

	@Test
	internal func aGrantedWriteReturnsThePathOfTheFileItWrote() async throws {
		let fixture = SaveFileFixture()
		await fixture.send(fixture.request(.text("# Notes\n"), name: "notes")).finish()

		let saved = try fixture.saved()
		let path = fixture.folder(.downloads).appending(path: "notes.md").path(percentEncoded: false)
		expectNoDifference(saved, .init(path: path, folder: .downloads, bytes: 8))
		expectNoDifference(try String(contentsOfFile: path, encoding: .utf8), "# Notes\n")
		#expect(fixture.store.automation.pending.isEmpty)
		let logged: [String] = fixture.store.automation.activity.map { entry in "\(entry.operation) \(entry.outcome)" }
		#expect(logged.contains("saveFile.downloads saved"))
	}

	/// Under Always Ask a write waits for the person, and writes only once they approve it.
	@Test
	internal func aWriteWaitsForApprovalUnderAlwaysAsk() async throws {
		let fixture = SaveFileFixture(policy: .alwaysAsk)
		let request = fixture.request(.text("draft"), folder: .temporary)
		await fixture.send(request).finish()

		expectNoDifference(fixture.store.automation.pending[request.id]?.awaitingApproval, true)
		expectNoDifference(fixture.waits, [request.id])
		expectNoDifference(fixture.files(in: .temporary), [])

		await fixture.store.send(.automation(.ui(.approve(request.id)))).finish()
		expectNoDifference(try fixture.saved().folder, .temporary)
		expectNoDifference(fixture.files(in: .temporary), ["notes.md"])
	}

	@Test(arguments: [AutomationSaveFolder.temporary, .chosen])
	internal func aFolderTheClientMayNotUseIsRefused(folder: AutomationSaveFolder) async throws {
		let fixture = SaveFileFixture(saving: .init(folders: [.downloads]))
		await fixture.send(fixture.request(.text("hello"), folder: folder)).finish()

		expectNoDifference(fixture.responses, [.failure(.folderNotAllowed)])
		expectNoDifference(fixture.files(in: .temporary), [])
	}

	@Test
	internal func theChosenFolderIsTheOneThePersonPicked() async throws {
		let fixture = SaveFileFixture()
		let chosen = fixture.root.appending(path: "Picked", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
		fixture.setSaving(.init(folders: [.chosen], chosenFolder: chosen.path(percentEncoded: false)))
		await fixture.send(fixture.request(.text("hello"), folder: .chosen)).finish()

		expectNoDifference(try fixture.saved().path, chosen.appending(path: "notes.md").path(percentEncoded: false))
	}

	/// A picked folder that's gone isn't made again.
	@Test
	internal func aMissingChosenFolderIsNotCreated() async throws {
		let fixture = SaveFileFixture()
		let chosen = fixture.root.appending(path: "Gone", directoryHint: .isDirectory)
		fixture.setSaving(.init(folders: [.chosen], chosenFolder: chosen.path(percentEncoded: false)))
		await fixture.send(fixture.request(.text("hello"), folder: .chosen)).finish()

		expectNoDifference(fixture.responses, [.failure(.fileUnavailable)])
		#expect(!FileManager.default.fileExists(atPath: chosen.path(percentEncoded: false)))
	}

	@Test
	internal func aTakenNameKeepsTheOldFileAndSavesUnderANewOne() async throws {
		let fixture = SaveFileFixture()
		try fixture.existing("old", named: "notes.md", in: .downloads)
		await fixture.send(fixture.request(.text("new"))).finish()

		expectNoDifference(try fixture.saved().name, "notes 2.md")
		expectNoDifference(try fixture.contents("notes.md", in: .downloads), "old")
		expectNoDifference(try fixture.contents("notes 2.md", in: .downloads), "new")
	}

	@Test(arguments: [AutomationSaveFileRequest.IfExists.fail, .replace])
	internal func aTakenNameFailsWithoutLeaveToReplace(ifExists: AutomationSaveFileRequest.IfExists) async throws {
		let fixture = SaveFileFixture()
		try fixture.existing("old", named: "notes.md", in: .downloads)
		await fixture.send(fixture.request(.text("new"), ifExists: ifExists)).finish()

		expectNoDifference(fixture.responses, [.failure(.fileExists)])
		expectNoDifference(try fixture.contents("notes.md", in: .downloads), "old")
		expectNoDifference(fixture.files(in: .downloads), ["notes.md"])
	}

	/// Replacing is destructive: Destructive Only asks before it, and it replaces once approved.
	@Test
	internal func replacingAsksAndThenReplaces() async throws {
		let fixture = SaveFileFixture(saving: .init(allowsReplacing: true), policy: .destructiveOnly)
		try fixture.existing("old", named: "notes.md", in: .downloads)
		let request = fixture.request(.text("new"), ifExists: .replace)
		await fixture.send(request).finish()
		expectNoDifference(fixture.store.automation.pending[request.id]?.awaitingApproval, true)
		expectNoDifference(try fixture.contents("notes.md", in: .downloads), "old")

		await fixture.store.send(.automation(.ui(.approve(request.id)))).finish()
		expectNoDifference(try fixture.saved().replaced, true)
		expectNoDifference(try fixture.contents("notes.md", in: .downloads), "new")
		expectNoDifference(fixture.files(in: .downloads), ["notes.md"])
	}

	/// A folder of the same name is never replaced.
	@Test
	internal func onlyARegularFileIsReplaced() async throws {
		let fixture = SaveFileFixture(saving: .init(allowsReplacing: true))
		let folder = fixture.folder(.downloads).appending(path: "notes.md", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		await fixture.send(fixture.request(.text("new"), ifExists: .replace)).finish()

		expectNoDifference(fixture.responses, [.failure(.fileExists)])
	}

	@Test
	internal func aFileOverTheLimitIsRefused() async throws {
		let fixture = SaveFileFixture(saving: .init(maximumBytes: 100_000), chatReply: String(repeating: "b", count: 120_000))
		let text = String(repeating: "a", count: 48_000)
		await fixture.send(fixture.request(.text(text))).finish()
		expectNoDifference(try fixture.saved().bytes, 48_000)

		// The chat isn't sent, so only the person's limit bounds it.
		await fixture.send(fixture.request(.conversation, operationID: UUID(91)), asAssistant: true).finish()
		expectNoDifference(fixture.responses.last, .failure(.limitExceeded))
	}

	@Test(arguments: ["../escape.md", ".hidden.md", "run.command", "page.html", "a:b.md", "   .md"])
	internal func namesThatAreNotPlainTextFilesAreRefused(name: String) async throws {
		let fixture = SaveFileFixture()
		await fixture.send(fixture.request(.text("x"), name: name)).finish()

		expectNoDifference(fixture.responses, [.failure(.invalidRequest)])
		expectNoDifference(fixture.files(in: .downloads), [])
	}

	@Test
	internal func theAssistantSavesItsChatAsMarkdown() async throws {
		let fixture = SaveFileFixture(chatReply: "Arx is a browser.")
		await fixture.send(fixture.request(.conversation, name: "chat"), asAssistant: true).finish()

		let saved = try fixture.saved()
		expectNoDifference(saved.name, "chat.md")
		expectNoDifference(try fixture.contents("chat.md", in: .downloads), ChatTranscriptMarkdown.markdown(try #require(fixture.conversation)))
		#expect(try fixture.contents("chat.md", in: .downloads).contains("Arx is a browser."))
	}

	/// Only Arx's own assistant answers in a chat; any other client has none to save.
	@Test
	internal func anOutsideClientHasNoChatToSave() async throws {
		let fixture = SaveFileFixture(chatReply: "Arx is a browser.")
		await fixture.send(fixture.request(.conversation)).finish()

		expectNoDifference(fixture.responses, [.failure(.invalidRequest)])
		expectNoDifference(fixture.files(in: .downloads), [])
	}

	@Test
	internal func revealShowsTheFileInFinder() async throws {
		let fixture = SaveFileFixture()
		var request = fixture.request(.text("hello"))
		if case var .saveFile(save) = request.operation {
			save.reveal = true
			request.operation = .saveFile(save)
		}
		await fixture.send(request).finish()

		let saved = try fixture.saved()
		expectNoDifference(saved.revealed, true)
		expectNoDifference(fixture.revealed.map { $0.path(percentEncoded: false) }, [saved.path])
	}

	/// The scope is kept with the client, and a saved grant without one decodes to the default.
	@Test
	internal func theScopeIsSavedWithTheClient() throws {
		var client = AutomationClient(
			id: UUID(1),
			name: "Fixture",
			credentialDigest: String(repeating: "a", count: 64),
			capabilities: [.saveFiles],
			grantRevision: UUID(2)
		)
		let plain = try JSONDecoder().decode(AutomationClient.self, from: JSONEncoder().encode(client))
		expectNoDifference(plain.fileSaving, .default)
		#expect(try !String(decoding: JSONEncoder().encode(client), as: UTF8.self).contains("fileSaving"))

		client.fileSaving = .init(folders: [.chosen], chosenFolder: "/Users/me/Notes", allowsReplacing: true, maximumBytes: 10_000_000)
		let decoded = try JSONDecoder().decode(AutomationClient.self, from: JSONEncoder().encode(client))
		expectNoDifference(decoded.fileSaving, client.fileSaving)
	}

	/// Only the Extensive and Full presets save files; the default one doesn't.
	@Test
	internal func onlyTheWidestPresetsSaveFiles() {
		for preset in AutomationPreset.allCases {
			let saves: Bool = preset.capabilities(developerMode: false).contains(.saveFiles)
			let wide: Bool = preset >= AutomationPreset.extensive
			#expect(saves == wide, "\(preset)")
		}
		#expect(!AutomationPreset.default.capabilities(developerMode: true).contains(.saveFiles))
	}
}

@MainActor
private final class SaveFileFixture {
	fileprivate var store: StoreOf<BrowserAutomation>!
	fileprivate let root: URL
	fileprivate var responses: [AutomationResult] = []
	fileprivate var waits: [UUID] = []
	fileprivate var revealed: [URL] = []
	fileprivate var conversation: AgentConversation?
	private let profileID: Profile.ID
	private var requests: [UUID: AutomationRequest] = [:]
	private let snapshots: [BrowserCore.Tab.ID: BrowserSessionSnapshot] = [:]

	fileprivate init(
		grant: Bool = true,
		saving: AutomationFileSaving = .default,
		policy: AutomationApprovalPolicy = .never,
		chatReply: String? = nil
	) {
		let organization = IntegrationFeatureTests().fixture()
		self.profileID = organization.tabs[0].profileID
		self.root = FileManager.default.temporaryDirectory
			.appending(path: "AutomationSaveFileFeatureTests-\(UUID().uuidString)", directoryHint: .isDirectory)

		var client = AutomationClient(
			id: UUID(80),
			name: "Fixture",
			credentialDigest: String(repeating: "a", count: 64),
			scopes: [.profile(profileID)],
			capabilities: grant ? [.read, .saveFiles] : [.read],
			approvalPolicy: policy,
			grantRevision: UUID(82)
		)
		client.fileSaving = saving
		var assistant = AutomationClient(
			id: UUID(85),
			name: "Assistant",
			credentialDigest: String(repeating: "b", count: 64),
			scopes: [.profile(profileID)],
			capabilities: [.read, .saveFiles],
			approvalPolicy: .never,
			grantRevision: UUID(86)
		)
		assistant.fileSaving = saving
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id, id: UUID(70)),
			automation: .init(isEnabled: true, clients: [client, assistant])
		)
		state.automation.sessions[UUID(81)] = client.id
		state.automation.sessions[UUID(87)] = assistant.id
		if let chatReply {
			// The second client is the profile's assistant, answering in a chat whose turn runs.
			let conversation: AgentConversation = Self.conversation(in: profileID, reply: chatReply)
			let entry: AssistantAutomationClient = AssistantAutomationClient(profileID: profileID, clientID: assistant.id)
			state.automationPreferences.assistantClients = [entry]
			let turn: ChatTurn = ChatTurn(prompt: "What is Arx?", attachments: [], promptID: UUID(201), replyID: UUID(202))
			var turns: [AgentConversation.ID: ChatTurn] = [:]
			turns[conversation.id] = turn
			let conversations: IdentifiedArrayOf<AgentConversation> = IdentifiedArrayOf(uniqueElements: [conversation])
			let chat: ChatFeature.State = ChatFeature.State(id: profileID, conversations: conversations, turns: turns)
			state.chats = IdentifiedArrayOf(uniqueElements: [chat])
			self.conversation = conversation
		}
		let reducer: BrowserAutomation = BrowserAutomation()
		self.store = Store(initialState: state) { reducer } withDependencies: { [weak self] (dependencies: inout DependencyValues) in
			self?.configure(&dependencies)
		}
	}

	private func configure(_ dependencies: inout DependencyValues) {
		let root: URL = root
		let downloads: URL = root.appending(path: "Downloads", directoryHint: .isDirectory)
		let temporary: URL = root.appending(path: "Temporary", directoryHint: .isDirectory)
		let now: Date = Date(timeIntervalSince1970: 100)
		dependencies.uuid = .incrementing
		dependencies.date.now = now
		dependencies.browserEngine.snapshot = { (_: BrowserCore.Tab.ID) -> BrowserSessionSnapshot? in nil }
		dependencies.automationSaveFolders = AutomationSaveFolders(
			downloads: { downloads },
			temporary: { temporary },
			reveal: { [weak self] (url: URL) async -> Void in
				await MainActor.run { self?.revealed.append(url) }
			}
		)
		dependencies.automationControl.authorize = { [weak self] (id: UUID) -> Bool in
			guard let self else { return false }
			let state: AppFeature.State = self.store.state
			return state.automationCanExecute(id, snapshots: self.snapshots, now: now)
		}
		dependencies.automationControl.waitForUser = { [weak self] (id: UUID, _: AutomationUserWait) in
			self?.waits.append(id)
		}
		dependencies.automationControl.respond = { [weak self] (id: UUID, result: AutomationResult) in
			guard let self, let request = self.requests[id] else { return }
			let state: AppFeature.State = self.store.state
			let failure: AutomationFailure? = state.automationResponseValidation(request, result: result, snapshots: self.snapshots)
			let response: AutomationResult = failure.map { AutomationResult.failure($0) } ?? result
			self.responses.append(response)
		}
	}

	deinit {
		try? FileManager.default.removeItem(at: root)
	}

	fileprivate func folder(_ folder: AutomationSaveFolder) -> URL {
		switch folder {
		case .downloads: root.appending(path: "Downloads", directoryHint: .isDirectory)
		case .temporary: root.appending(path: "Temporary", directoryHint: .isDirectory)
		case .chosen: root.appending(path: "Picked", directoryHint: .isDirectory)
		}
	}

	fileprivate func files(in folder: AutomationSaveFolder) -> [String] {
		let names = try? FileManager.default.contentsOfDirectory(atPath: self.folder(folder).path(percentEncoded: false))
		return (names ?? []).sorted()
	}

	fileprivate func existing(_ text: String, named name: String, in folder: AutomationSaveFolder) throws {
		let url = self.folder(folder)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		try Data(text.utf8).write(to: url.appending(path: name))
	}

	fileprivate func contents(_ name: String, in folder: AutomationSaveFolder) throws -> String {
		try String(contentsOf: self.folder(folder).appending(path: name), encoding: .utf8)
	}

	fileprivate func saved() throws -> AutomationSavedFile {
		guard case let .savedFile(file) = try #require(responses.last) else {
			Issue.record("Nothing was saved: \(responses)")
			throw AutomationFailure.invalidRequest
		}
		return file
	}

	fileprivate func setSaving(_ saving: AutomationFileSaving) {
		var client = store.automationPreferences.clients[0]
		client.fileSaving = saving
		store.send(.automation(.ui(.updateClient(client))))
	}

	private static func conversation(in profileID: Profile.ID, reply: String) -> AgentConversation {
		.init(
			id: .init(rawValue: UUID(200)),
			profileID: profileID,
			provider: .claude,
			title: "About Arx",
			createdAt: Date(timeIntervalSince1970: 0),
			updatedAt: Date(timeIntervalSince1970: 10),
			messages: [
				.init(id: UUID(201), role: .user, text: "What is Arx?", createdAt: Date(timeIntervalSince1970: 1)),
				.init(id: UUID(202), role: .assistant, text: reply, createdAt: Date(timeIntervalSince1970: 2)),
			]
		)
	}

	fileprivate func request(
		_ content: AutomationSaveFileRequest.Content,
		name: String = "notes.md",
		folder: AutomationSaveFolder = .downloads,
		ifExists: AutomationSaveFileRequest.IfExists = .rename,
		operationID: UUID = UUID(90)
	) -> AutomationRequest {
		.init(
			id: UUID(),
			clientID: UUID(80),
			sessionID: UUID(81),
			operation: .saveFile(.init(
				operationID: operationID,
				name: name,
				folder: folder,
				content: content,
				ifExists: ifExists
			))
		)
	}

	fileprivate func send(
		_ request: AutomationRequest,
		asAssistant: Bool = false
	) -> StoreTask {
		var request = request
		if asAssistant {
			request.clientID = UUID(85)
			request.sessionID = UUID(87)
		}
		requests[request.id] = request
		return store.send(.automation(.event(.host(.request(request)))))
	}
}
