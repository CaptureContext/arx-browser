import AppUI
import BrowserCore
import Foundation
import _ComposableArchitecture

/// Settings › General › Search Shortcuts: the person's shortcuts, edited in a sheet (DEV-1001),
/// and the search over Helium's bundled bangs (DEV-782). The shortcuts are a shared key:
/// AppFeature saves their edits.
@Reducer
public struct SettingsSearchShortcuts {
	@ObservableState
	public struct State: Equatable {
		public var error: String?
		public var draft: SearchShortcut
		public var editingKeyword: String?

		/// The search shortcut editor is open: for `editingKeyword`, or for a new shortcut.
		public var isEditingShortcut: Bool
		public var bangQuery: String

		/// The user's search shortcuts. Validated before every write.
		@Shared
		public var shortcuts: [SearchShortcut]

		public init(
			error: String? = nil,
			draft: SearchShortcut = .init(
				name: "",
				keyword: "",
				template: "https://capturecontext.dev/search?q={query}"
			),
			editingKeyword: String? = nil,
			bangQuery: String = ""
		) {
			self.error = error
			self.draft = draft
			self.editingKeyword = editingKeyword
			self.isEditingShortcut = editingKeyword != nil
			self.bangQuery = bangQuery
			self._shortcuts = Shared(.searchShortcuts)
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
			/// Opens the editor for a new search shortcut.
			case addShortcut
			case editShortcut(String)
			case cancelShortcutEdit
			case draftChanged(SearchShortcut)
			case saveShortcut
			case deleteShortcut(String)
			case toggleShortcut(String)
			case bangQueryChanged(String)
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {}

		@CasePathable
		public enum Observation: Sendable {}
	}

	public init() {}

	/// Bundled bangs listed on the page: the most popular first, or those matching `query`.
	public static func bundledBangResults(_ bangs: BangCatalog, query: String) -> [BangCatalog.Bang] {
		bangs.search(query, limit: 50)
	}

	public var body: some ReducerOf<Self> {
		// Search shortcuts are a shared key: AppFeature saves their edits.
		Pullback(\.ui.addShortcut) { state in
			state.draft = .newSearchShortcut
			state.editingKeyword = nil
			state.isEditingShortcut = true
			state.error = nil
			return .none
		}

		Pullback(\.ui.editShortcut) { state, keyword in
			guard let shortcut = state.shortcuts.first(where: { $0.id == keyword })
			else { return .none }

			state.draft = shortcut
			state.editingKeyword = keyword
			state.isEditingShortcut = true
			state.error = nil
			return .none
		}

		Pullback(\.ui.cancelShortcutEdit) { state in
			state.draft = .newSearchShortcut
			state.editingKeyword = nil
			state.isEditingShortcut = false
			state.error = nil
			return .none
		}

		Pullback(\.ui.draftChanged) { state, draft in
			state.draft = draft
			state.error = nil
			return .none
		}

		Pullback(\.ui.saveShortcut) { state in
			var shortcuts = state.shortcuts
			shortcuts.removeAll { $0.id == state.editingKeyword }
			shortcuts.append(state.draft)
			do {
				try BrowserPreferences(searchShortcuts: shortcuts).validate()
			} catch {
				state.error = String.localized(.appUI.search.invalidShortcut)
				return .none
			}
			state.$shortcuts.withLock { $0 = shortcuts }
			state.editingKeyword = nil
			state.isEditingShortcut = false
			state.draft = .newSearchShortcut
			state.error = nil
			return .none
		}

		Pullback(\.ui.deleteShortcut) { state, keyword in
			state.$shortcuts.withLock { $0.removeAll { $0.id == keyword } }
			if state.editingKeyword == keyword {
				state.editingKeyword = nil
				state.isEditingShortcut = false
				state.draft = .newSearchShortcut
				state.error = nil
			}
			return .none
		}

		Pullback(\.ui.toggleShortcut) { state, keyword in
			guard let index = state.shortcuts.firstIndex(where: { $0.id == keyword })
			else { return .none }

			state.$shortcuts.withLock { $0[index].isEnabled.toggle() }
			return .none
		}

		Pullback(\.ui.bangQueryChanged) { state, query in
			state.bangQuery = query
			return .none
		}
	}
}
