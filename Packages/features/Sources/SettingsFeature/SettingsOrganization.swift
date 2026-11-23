import AppUI
import BrowserCore
import BrowserWorkspaceClient
import WorkspaceSync
import _ComposableArchitecture

/// Profiles and spaces: the editor sheet that adds, renames and removes them, and the change on its
/// way to AppFeature, which applies it to the workspace (`delegate(.changeOrganization)`) and
/// answers with `organizationChanged` or `organizationChangeFailed`.
@Reducer
public struct SettingsOrganization {
	@ObservableState
	public struct State: Equatable {
		public var organizationEditor: OrganizationEditor
		public var organizationEditorIsPresented: Bool
		public var isManagingOrganization: Bool
		public var organizationError: String?

		/// Erasing a profile's website data can be offered: AppFeature sets it.
		public var retirementAvailable: Bool

		public init(
			organizationEditor: OrganizationEditor = .init(),
			organizationEditorIsPresented: Bool = false,
			isManagingOrganization: Bool = false,
			organizationError: String? = nil,
			retirementAvailable: Bool = false
		) {
			self.organizationEditor = organizationEditor
			self.organizationEditorIsPresented = organizationEditorIsPresented
			self.isManagingOrganization = isManagingOrganization
			self.organizationError = organizationError
			self.retirementAvailable = retirementAvailable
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
			case editOrganization(OrganizationEditor)
			case organizationEditorChanged(OrganizationEditor)
			case dismissOrganizationEditor
			case organizationEditorPresented(Bool)
			case submitOrganizationEditor

			/// Retry on a profile whose removal didn't finish. AppFeature's ProfileRetirement handles
			/// it; nothing here does.
			case retryProfileRetirement(Profile.ID)
			case changeOrganization(OrganizationChange)

			/// Keep on a profile or space marked for deletion, with everything in it (DEV-1336): clears the
			/// mark on every Mac and cancels the removal.
			case keepMarked(Set<UUID>)
		}

		@CasePathable
		public enum Event: Sendable {
			case organizationChanged
			case organizationChangeFailed(String)
		}

		@CasePathable
		public enum Delegate: Sendable {
			case retireProfile(Profile.ID)
			case changeOrganization(OrganizationChange)
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.uuid)
	private var uuid

	@Dependency(\.workspaceDocument)
	private var document

	@Dependency(\.workspaceSync)
	private var sync

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.editOrganization) { state, editor in
			guard !state.isManagingOrganization else { return .none }
			state.organizationEditor = editor
			state.organizationEditorIsPresented = true
			state.organizationError = nil
			return .none
		}

		Pullback(\.ui.organizationEditorChanged) { state, editor in
			guard !state.isManagingOrganization else { return .none }
			state.organizationEditor = editor
			state.organizationError = nil
			return .none
		}

		Pullback(\.ui.organizationEditorPresented) { state, presented in
			guard !state.isManagingOrganization else { return .none }
			state.organizationEditorIsPresented = presented
			return .none
		}

		Pullback(\.ui.dismissOrganizationEditor) { state in
			guard !state.isManagingOrganization else { return .none }
			state.organizationEditorIsPresented = false
			state.organizationError = nil
			return .none
		}

		Pullback(\.ui.submitOrganizationEditor) { state in

			// A change commits at once and closes the editor, keeping its name: a second Return
			// for the same sheet (DEV-774) finds it closed and creates nothing.
			guard
				state.organizationEditorIsPresented,
				!state.isManagingOrganization
			else { return .none }
			let editor = state.organizationEditor

			// "Delete from This Mac Only" (DEV-1336) reaches the store before the save that removes it,
			// when the sheet asked: another Mac syncs Profiles and spaces, and none removed it already.
			@SharedReader(.iCloudRemoval)
			var iCloudRemoval

			let keep: Effect<Action> = if
				iCloudRemoval.asksWhere,
				editor.keepsElsewhere,
				let id = editor.removedID,
				iCloudRemoval.marked[id] == nil
			{
				.run { [document] _ in document.keepRemovalOnThisMac([id]) }
			} else {
				.none
			}
			if case let .removeProfile(id) = editor.kind, editor.eraseWebsiteData {
				let isErasureConfirmed = state.retirementAvailable
				&& editor.eraseConfirmation == editor.name

				guard isErasureConfirmed else { return .none }

				state.isManagingOrganization = true
				state.organizationError = nil
				return .concatenate(keep, .send(.delegate(.retireProfile(id))))
			}
			do {
				let change = try state.organizationEditor.change(uuid: { uuid() })
				return .concatenate(keep, .send(.ui(.changeOrganization(change))))

			} catch {
				state.organizationError = organizationErrorMessage(error)
				return .none
			}
		}

		Pullback(\.ui.keepMarked) { _, ids in
			.run { [sync] _ in await sync.keep(ids) }
		}

		Pullback(\.ui.changeOrganization) { state, change in
			guard !state.isManagingOrganization else { return .none }
			state.isManagingOrganization = true
			state.organizationError = nil
			return .send(.delegate(.changeOrganization(change)))
		}

		Pullback(\.event.organizationChanged) { state in
			state.isManagingOrganization = false
			state.organizationEditorIsPresented = false
			state.organizationError = nil
			return .none
		}

		Pullback(\.event.organizationChangeFailed) { state, message in
			state.isManagingOrganization = false
			state.organizationError = message
			return .none
		}
	}
}

public func organizationErrorMessage(_ error: Error) -> String {
	switch error as? OrganizationChangeError {
	case .emptyName: String.localized(.appUI.management.emptyName)
	case .lastProfile: String.localized(.appUI.management.lastProfile)
	case .profileHasSpaces: String.localized(.appUI.management.profileHasSpaces)
	case .lastSpace: String.localized(.appUI.management.lastSpace)
	case .invalidSite: String.localized(.appUI.management.invalidSite)
	case .missingItem, nil: String.localized(.appUI.management.invalidChange)
	}
}
