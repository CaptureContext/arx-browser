import BrowserCore
import SidebarFeature
import _ComposableArchitecture

/// The window's undo steps: adding and dropping them, shared with the other windows. An action group on the window's state (`CombineReducers(filter:)`).
@CasePathable
public enum WindowUndoAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	/// A step another window, Settings or an agent made, which ⌘Z here takes back too
	/// (DEV-1030).
	case appendUndo(OrganizationUndo)

	/// Another window took this step back, or found it can't be: it goes from here too.
	case dropUndo(OrganizationUndo)

	/// These tabs went to another window again, by Move to Window or a drop: an earlier Move to
	/// Window of them, but `keeping`, is no longer a step, so ⌘Z never pulls them back from
	/// where they went last (DEV-1030).
	case dropWindowMoves([BrowserCore.Tab.ID], keeping: OrganizationUndo?)

	/// These open tabs went to another window: a step here that made them would close them
	/// there, so it's no longer one (DEV-1030).
	case dropStepsMaking([BrowserCore.Tab.ID])

	@CasePathable
	public enum UI: Sendable {
	}

	@CasePathable
	public enum Event: Sendable {
	}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}

/// The window's ⌘Z history (DEV-1030). The sidebar keeps the steps and takes them back; this
/// shows the space a step was made in again, and passes steps to and from the other windows
/// through the app.
@Reducer
internal struct WindowUndo {
	internal typealias State = MainFeature.State
	internal typealias Action = MainFeature.Action

	internal var body: some ReducerOf<Self> {
		Pullback(\.sidebar.delegate.undid) { state, step in
			guard !state.isPrivate else { return .none }

			let undid: Effect<Action> = .send(.delegate(.undid(step)))
			guard
				state.sidebar.windowUndo,
				let spaceID = step.spaceID,
				spaceID != state.sidebar.spaceID,
				state.sidebar.organization.spaces[id: spaceID] != nil
			else { return undid }

			return .concatenate(.send(.sidebar(.ui(.spaceSelected(spaceID)))), undid)
		}

		CombineReducers(filter: \.windowUndo) {
			Pullback(\.windowUndo.appendUndo) { state, step in
				guard !state.isPrivate, state.sidebar.windowUndo else { return .none }

				state.sidebar.appendUndo(step)
				return .none
			}

			Pullback(\.windowUndo.dropUndo) { state, step in
				state.sidebar.undo.removeAll { $0.isSameChange(as: step) }
				return .none
			}

			Pullback(\.windowUndo.dropWindowMoves) { state, value in
				let (tabs, kept) = value
				let moved = Set(tabs)

				// The whole older step goes: its workspaces hold the moved-on tabs' move too, so taking
				// back the rest would pull them from where they went (DEV-1190).
				state.sidebar.undo.removeAll { step in
					guard
						let move = step.windowMove,
						kept.map({ !step.isSameChange(as: $0) }) ?? true
					else { return false }

					return !moved.isDisjoint(with: move.tabs)
				}
				return .none
			}

			Pullback(\.windowUndo.dropStepsMaking) { state, tabs in
				state.sidebar.dropStepsMaking(Set(tabs))
				return .none
			}
		}
	}
}
