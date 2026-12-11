import AppUI
import BrowserCore
import BrowserWorkspaceClient
import Foundation
import _ComposableArchitecture

/// Settings › Assistant › AI Commands (DEV-1512, DEV-1513): the person's commands, edited in a
/// sheet and reordered, and the automations with their switches and recent activity. Commands and
/// automations are shared keys: AppFeature saves their edits, and runs the automations.
@Reducer
public struct SettingsAICommands {
	@ObservableState
	public struct State: Equatable {
		/// The person's commands. Validated before every write.
		@Shared
		public var commands: [AICommand]

		/// Every automation and the switch for all of them. Validated before every write.
		@Shared
		public var automations: AIAutomationPreferences

		/// The command in the sheet: a new one or a copy of a saved one.
		public var commandDraft: AICommand?
		public var isNewCommand: Bool

		/// The automation in the sheet.
		public var automationDraft: AIAutomation?
		public var isNewAutomation: Bool

		/// Why the sheet's Save didn't save.
		public var error: String?

		/// This launch's automation runs, newest first, as AppFeature reports them.
		public var activity: [AIAutomationRun]

		public init(activity: [AIAutomationRun] = []) {
			self._commands = Shared(.aiCommands)
			self._automations = Shared(.aiAutomations)
			self.commandDraft = nil
			self.isNewCommand = false
			self.automationDraft = nil
			self.isNewAutomation = false
			self.error = nil
			self.activity = activity
		}

		/// How many commands the page lists: Arx's and the person's.
		public var commandCount: Int {
			BuiltInAICommand.allCases.count + commands.count
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(Observation)

		@CasePathable
		public enum UI: Sendable {
			case addCommand
			case editCommand(UUID)
			case commandDraftChanged(AICommand)
			case saveCommand
			case cancelCommand
			case deleteCommand(UUID)

			/// Move Up (-1) or Move Down (+1).
			case moveCommand(UUID, by: Int)

			/// Allow Automations.
			case automationsAllowed(Bool)
			case automationToggled(UUID, Bool)
			case addAutomation
			case editAutomation(UUID)
			case automationDraftChanged(AIAutomation)
			case saveAutomation
			case cancelAutomation
			case deleteAutomation(UUID)

			/// Stop on a running entry in Activity.
			case stopRun(UUID)

			/// Apply or Dismiss on a suggestion in Activity (DEV-1518).
			case applySuggestion(UUID)
			case dismissSuggestion(UUID)
		}

		@CasePathable
		public enum Event: Sendable {
			/// AppFeature's runs changed.
			case activityChanged([AIAutomationRun])
		}

		@CasePathable
		public enum Delegate: Sendable {
			/// AppFeature stops the run.
			case stopRun(UUID)

			/// AppFeature applies the run's suggestion, if it's still within its scope (DEV-1518).
			case applySuggestion(UUID)

			/// AppFeature drops the run's suggestion.
			case dismissSuggestion(UUID)

			/// Allow Automations went off: AppFeature stops every run.
			case automationsTurnedOff
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.uuid)
	private var uuid

	public init() {}

	public var body: some ReducerOf<Self> {
		// Commands
		Pullback(\.ui.addCommand) { [uuid] state in
			state.commandDraft = .draft(id: uuid())
			state.isNewCommand = true
			state.error = nil
			return .none
		}

		Pullback(\.ui.editCommand) { state, id in
			guard let command = state.commands.first(where: { $0.id == id })
			else { return .none }

			state.commandDraft = command
			state.isNewCommand = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.commandDraftChanged) { state, draft in
			guard state.commandDraft?.id == draft.id else { return .none }
			state.commandDraft = draft
			state.error = nil
			return .none
		}

		Pullback(\.ui.saveCommand) { state in
			guard var draft = state.commandDraft else { return .none }
			draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
			draft.prompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)

			var commands = state.commands
			if let index = commands.firstIndex(where: { $0.id == draft.id }) {
				commands[index] = draft
			} else {
				commands.append(draft)
			}
			do {
				try commands.validate()
			} catch {
				state.error = String.localized(.appUI.aiCommands.invalid)
				return .none
			}
			state.$commands.withLock { $0 = commands }
			state.commandDraft = nil
			state.isNewCommand = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.cancelCommand) { state in
			state.commandDraft = nil
			state.isNewCommand = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.deleteCommand) { state, id in
			state.$commands.withLock { $0.removeAll { $0.id == id } }

			// Its keys go with it (DEV-1518).
			@Shared(.aiCommandShortcuts)
			var shortcuts
			if shortcuts.shortcut(for: .custom(id)) != nil {
				$shortcuts.withLock { $0.setShortcut(nil, for: .custom(id)) }
			}
			if state.commandDraft?.id == id {
				state.commandDraft = nil
				state.isNewCommand = false
				state.error = nil
			}
			return .none
		}

		Pullback(\.ui.moveCommand) { state, value in
			let (id, offset) = value
			state.$commands.withLock { $0.move(id, by: offset) }
			return .none
		}

		// Automations
		Pullback(\.ui.automationsAllowed) { state, isAllowed in
			guard state.automations.isEnabled != isAllowed else { return .none }
			state.$automations.withLock { $0.isEnabled = isAllowed }
			return isAllowed ? .none : .send(.delegate(.automationsTurnedOff))
		}

		Pullback(\.ui.automationToggled) { state, value in
			let (id, isEnabled) = value
			guard let index = state.automations.automations.firstIndex(where: { $0.id == id })
			else { return .none }

			state.$automations.withLock { $0.automations[index].isEnabled = isEnabled }
			return .none
		}

		Pullback(\.ui.addAutomation) { [uuid] state in
			state.automationDraft = .init(id: uuid(), name: "", trigger: .tabMenu, isEnabled: true)
			state.isNewAutomation = true
			state.error = nil
			return .none
		}

		Pullback(\.ui.editAutomation) { state, id in
			guard let automation = state.automations.automations.first(where: { $0.id == id })
			else { return .none }

			state.automationDraft = automation
			state.isNewAutomation = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.automationDraftChanged) { state, draft in
			guard state.automationDraft?.id == draft.id else { return .none }
			var draft = draft

			// A trigger offers only some actions (DEV-1518): a download can only be noted.
			if !draft.trigger.actions.contains(draft.action), let first = draft.trigger.actions.first {
				draft.action = first
			}
			if !draft.action.canAskFirst { draft.asksFirst = false }
			state.automationDraft = draft
			state.error = nil
			return .none
		}

		Pullback(\.ui.saveAutomation) { state in
			guard var draft = state.automationDraft else { return .none }

			// A default keeps its name, which Settings shows in the person's language.
			if draft.isDefault, let saved = AIAutomation.defaults.first(where: { $0.id == draft.id }) {
				draft.name = saved.name
			}
			draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
			draft.instructions = draft.instructions.trimmingCharacters(in: .whitespacesAndNewlines)

			// The site as a host (DEV-1518): "https://www.GitHub.com/x" is github.com.
			if draft.trigger == .pageLoaded {
				guard let site = AIAutomation.site(from: draft.site) else {
					state.error = String.localized(.appUI.aiAutomations.invalidSite)
					return .none
				}
				draft.site = site
			} else {
				draft.site = ""
			}

			var preferences = state.automations
			if let index = preferences.automations.firstIndex(where: { $0.id == draft.id }) {
				preferences.automations[index] = draft
			} else {
				preferences.automations.append(draft)
			}
			do {
				try preferences.validate()
			} catch {
				state.error = String.localized(.appUI.aiAutomations.invalid)
				return .none
			}
			state.$automations.withLock { $0 = preferences }
			state.automationDraft = nil
			state.isNewAutomation = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.cancelAutomation) { state in
			state.automationDraft = nil
			state.isNewAutomation = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.deleteAutomation) { state, id in
			// The defaults are turned off, never deleted.
			guard !AIAutomation.defaults.contains(where: { $0.id == id }) else { return .none }
			state.$automations.withLock { $0.automations.removeAll { $0.id == id } }
			if state.automationDraft?.id == id {
				state.automationDraft = nil
				state.isNewAutomation = false
				state.error = nil
			}
			return .none
		}

		Pullback(\.ui.stopRun) { _, id in
			.send(.delegate(.stopRun(id)))
		}

		Pullback(\.ui.applySuggestion) { _, id in
			.send(.delegate(.applySuggestion(id)))
		}

		Pullback(\.ui.dismissSuggestion) { _, id in
			.send(.delegate(.dismissSuggestion(id)))
		}

		Pullback(\.event.activityChanged) { state, runs in
			state.activity = runs
			return .none
		}
	}
}
