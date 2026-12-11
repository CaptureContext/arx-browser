import BrowserCore
import BrowserWorkspaceClient
import CustomDump
import Foundation
@testable import SettingsFeature
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1512 and DEV-1513: Settings › Assistant › AI Commands creates, edits, reorders and deletes
/// the person's commands, and lists, creates and toggles automations, through the shared keys
/// AppFeature saves.
@Suite(.dependencies)
@MainActor
internal struct SettingsAICommandsReducerTests {
	private func makeStore() -> TestStoreOf<SettingsAICommands> {
		TestStore(initialState: SettingsAICommands.State()) {
			SettingsAICommands()
		} withDependencies: {
			$0.uuid = .incrementing
		}
	}

	@Test
	internal func addingACommandSavesItAfterTheOthers() async {
		let store = makeStore()
		store.exhaustivity = .off

		await store.send(.ui(.addCommand))
		var draft = try! #require(store.state.commandDraft)
		draft.name = "  Checklist "
		draft.prompt = "Make {page} a checklist"
		await store.send(.ui(.commandDraftChanged(draft)))
		await store.send(.ui(.saveCommand))

		expectNoDifference(store.state.commands.map(\.name), ["Checklist"])
		#expect(store.state.commandDraft == nil)
		#expect(store.state.commandCount == 4)

		@Shared(.aiCommands)
		var saved
		expectNoDifference(saved.map(\.prompt), ["Make {page} a checklist"])
	}

	@Test
	internal func anInvalidCommandIsntSaved() async {
		let store = makeStore()
		store.exhaustivity = .off

		await store.send(.ui(.addCommand))
		await store.send(.ui(.saveCommand))

		#expect(store.state.commands.isEmpty)
		#expect(store.state.commandDraft != nil)
		#expect(store.state.error != nil)
	}

	@Test
	internal func editingReplacesTheCommandInPlace() async {
		let store = makeStore()
		store.exhaustivity = .off
		let a = AICommand(id: UUID(1), name: "A", prompt: "a")
		let b = AICommand(id: UUID(2), name: "B", prompt: "b")
		store.state.$commands.withLock { $0 = [a, b] }

		await store.send(.ui(.editCommand(a.id)))
		var draft = try! #require(store.state.commandDraft)
		draft.prompt = "changed"
		draft.symbol = "sparkles"
		await store.send(.ui(.commandDraftChanged(draft)))
		await store.send(.ui(.saveCommand))

		expectNoDifference(store.state.commands.map(\.prompt), ["changed", "b"])
		expectNoDifference(store.state.commands.first?.symbol, "sparkles")
	}

	@Test
	internal func commandsReorderAndDelete() async {
		let store = makeStore()
		store.exhaustivity = .off
		let commands = (1 ... 3).map { AICommand(id: UUID($0), name: "\($0)", prompt: "p") }
		store.state.$commands.withLock { $0 = commands }

		await store.send(.ui(.moveCommand(UUID(3), by: -1)))
		expectNoDifference(store.state.commands.map(\.name), ["1", "3", "2"])
		await store.send(.ui(.moveCommand(UUID(1), by: 1)))
		expectNoDifference(store.state.commands.map(\.name), ["3", "1", "2"])

		await store.send(.ui(.deleteCommand(UUID(1))))
		expectNoDifference(store.state.commands.map(\.name), ["3", "2"])
	}

	@Test
	internal func automationsStartOffAndToggle() async {
		let store = makeStore()
		store.exhaustivity = .off
		#expect(!store.state.automations.isEnabled)
		#expect(store.state.automations.automations.allSatisfy { !$0.isEnabled })

		await store.send(.ui(.automationsAllowed(true)))
		await store.send(.ui(.automationToggled(AIAutomation.defaults[0].id, true)))

		@Shared(.aiAutomations)
		var saved
		#expect(saved.isEnabled)
		expectNoDifference(saved.active(for: .tabPinned).map(\.id), [AIAutomation.defaults[0].id])
	}

	@Test
	internal func turningAutomationsOffTellsTheAppToStopRuns() async {
		let store = makeStore()
		store.exhaustivity = .off
		await store.send(.ui(.automationsAllowed(true)))
		await store.send(.ui(.automationsAllowed(false)))
		await store.receive(\.delegate.automationsTurnedOff)
	}

	@Test
	internal func addingAnAutomationAndDeletingIt() async {
		let store = makeStore()
		store.exhaustivity = .off

		await store.send(.ui(.addAutomation))
		var draft = try! #require(store.state.automationDraft)
		draft.name = "Tidy title"
		draft.trigger = .tabPinned
		draft.instructions = "Two words"
		await store.send(.ui(.automationDraftChanged(draft)))
		await store.send(.ui(.saveAutomation))

		let added = try! #require(store.state.automations.automations.last)
		expectNoDifference(added.name, "Tidy title")
		expectNoDifference(added.trigger, .tabPinned)
		#expect(added.isEnabled)
		#expect(added.prompt.contains("Two words"))

		await store.send(.ui(.deleteAutomation(added.id)))
		expectNoDifference(store.state.automations.automations, AIAutomation.defaults)
	}

	@Test
	internal func theDefaultAutomationsCantBeDeletedOrRenamed() async {
		let store = makeStore()
		store.exhaustivity = .off
		let id = AIAutomation.defaults[1].id

		await store.send(.ui(.deleteAutomation(id)))
		#expect(store.state.automations.automations.contains { $0.id == id })

		await store.send(.ui(.editAutomation(id)))
		var draft = try! #require(store.state.automationDraft)
		draft.name = "Something else"
		draft.instructions = "Use emoji"
		await store.send(.ui(.automationDraftChanged(draft)))
		await store.send(.ui(.saveAutomation))
		let saved = try! #require(store.state.automations.automations.first { $0.id == id })
		expectNoDifference(saved.name, AIAutomation.defaults[1].name)
		expectNoDifference(saved.instructions, "Use emoji")
	}

	@Test
	internal func stopInActivityGoesToTheApp() async {
		let store = makeStore()
		store.exhaustivity = .off
		await store.send(.ui(.stopRun(UUID(9))))
		await store.receive(\.delegate.stopRun, UUID(9))
	}
}
