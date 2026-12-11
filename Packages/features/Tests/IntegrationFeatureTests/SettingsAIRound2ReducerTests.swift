import BrowserCore
import BrowserWorkspaceClient
import CustomDump
import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1518: the automation editor's new triggers, actions, site and Ask Before Applying, and AI
/// commands' keys in Settings › Shortcuts.
@Suite(.dependencies)
@MainActor
internal struct SettingsAIRound2ReducerTests {
	private let keys: BrowserCore.KeyboardShortcut = .init(key: "1", modifiers: [.command, .option, .control])

	// MARK: - Automations

	private func automationsStore() -> TestStoreOf<SettingsAICommands> {
		TestStore(initialState: SettingsAICommands.State()) {
			SettingsAICommands()
		} withDependencies: {
			$0.uuid = .incrementing
		}
	}

	@Test
	internal func aDownloadCanOnlyBeNoted() async throws {
		let store = automationsStore()
		store.exhaustivity = .off

		await store.send(.ui(.addAutomation))
		var draft = try #require(store.state.automationDraft)
		draft.asksFirst = true
		draft.trigger = .downloadFinished
		await store.send(.ui(.automationDraftChanged(draft)))

		#expect(store.state.automationDraft?.action == .notify)
		#expect(store.state.automationDraft?.asksFirst == false)
	}

	@Test
	internal func aSiteIsSavedAsAHost() async throws {
		let store = automationsStore()
		store.exhaustivity = .off

		await store.send(.ui(.addAutomation))
		var draft = try #require(store.state.automationDraft)
		draft.name = "GitHub"
		draft.trigger = .pageLoaded
		draft.site = "https://www.GitHub.com/pulls?q=1"
		await store.send(.ui(.automationDraftChanged(draft)))
		await store.send(.ui(.saveAutomation))

		@Shared(.aiAutomations)
		var saved
		expectNoDifference(saved.automations.last?.site, "github.com")
	}

	@Test
	internal func aPageAutomationNeedsASite() async throws {
		let store = automationsStore()
		store.exhaustivity = .off

		await store.send(.ui(.addAutomation))
		var draft = try #require(store.state.automationDraft)
		draft.name = "Nowhere"
		draft.trigger = .pageLoaded
		draft.site = "not a site"
		await store.send(.ui(.automationDraftChanged(draft)))
		await store.send(.ui(.saveAutomation))

		#expect(store.state.automationDraft != nil)
		#expect(store.state.error != nil)
	}

	@Test
	internal func applyAndDismissGoToTheApp() async {
		let store = automationsStore()
		let id = UUID(5)

		await store.send(.ui(.applySuggestion(id)))
		await store.receive(\.delegate.applySuggestion)
		await store.send(.ui(.dismissSuggestion(id)))
		await store.receive(\.delegate.dismissSuggestion)
	}

	@Test
	internal func removingACommandRemovesItsKeys() async {
		let command = AICommand(id: UUID(70), name: "Checklist", prompt: "Make {page} a checklist")
		@Shared(.aiCommands)
		var commands
		$commands.withLock { $0 = [command] }
		@Shared(.aiCommandShortcuts)
		var shortcuts
		$shortcuts.withLock { $0 = [.init(command: .custom(command.id), shortcut: keys)] }

		let store = automationsStore()
		store.exhaustivity = .off
		await store.send(.ui(.deleteCommand(command.id)))

		#expect(shortcuts.isEmpty)
	}

	// MARK: - Shortcuts

	private func shortcutsStore() -> TestStoreOf<SettingsShortcuts> {
		TestStore(initialState: SettingsShortcuts.State()) {
			SettingsShortcuts()
		}
	}

	@Test
	internal func anAICommandRecordsItsKeys() async {
		let store = shortcutsStore()
		store.exhaustivity = .off

		await store.send(.ui(.recordAICommandShortcut(.builtIn(.summarize))))
		#expect(store.state.isRecording)
		await store.send(.ui(.assignAICommandShortcut(.builtIn(.summarize), keys)))

		#expect(!store.state.isRecording)
		expectNoDifference(store.state.aiCommandShortcuts, [.init(command: .builtIn(.summarize), shortcut: keys)])
	}

	@Test
	internal func aCommandsKeysAreRefusedAndRecordingGoesOn() async throws {
		let store = shortcutsStore()
		store.exhaustivity = .off
		let command = try #require(BrowserCommand.allCases.first { !$0.defaultShortcuts.isEmpty })
		let taken = try #require(command.defaultShortcuts.first)

		await store.send(.ui(.recordAICommandShortcut(.builtIn(.explain))))
		await store.send(.ui(.assignAICommandShortcut(.builtIn(.explain), taken)))

		#expect(store.state.aiCommandShortcuts.isEmpty)
		#expect(store.state.recordingAICommand == .builtIn(.explain))
		#expect(store.state.aiCommandShortcutError == .init(command: .builtIn(.explain), failure: .takenByCommand(command)))
	}

	@Test
	internal func aCommandTakingAnAICommandsKeysTakesThemFromIt() async throws {
		let store = shortcutsStore()
		store.exhaustivity = .off
		let command = try #require(BrowserCommand.allCases.first { !$0.defaultShortcuts.isEmpty })

		await store.send(.ui(.assignAICommandShortcut(.builtIn(.takeaways), keys)))
		#expect(!store.state.aiCommandShortcuts.isEmpty)
		await store.send(.ui(.recordKeyboardShortcut(command)))
		await store.send(.ui(.assignKeyboardShortcut(command, keys)))

		#expect(store.state.aiCommandShortcuts.isEmpty)
	}

	@Test
	internal func startingACommandsRecordingEndsAnAICommandsOne() async throws {
		let store = shortcutsStore()
		store.exhaustivity = .off
		let command = try #require(BrowserCommand.allCases.first)

		await store.send(.ui(.recordAICommandShortcut(.builtIn(.summarize))))
		await store.send(.ui(.recordKeyboardShortcut(command)))

		#expect(store.state.recordingAICommand == nil)
		#expect(store.state.recordingCommand == command)
	}
}
