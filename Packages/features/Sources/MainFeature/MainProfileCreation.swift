import AppUI
import BrowserCore
import SidebarFeature
import _ComposableArchitecture

/// The window's New Profile sheet while it's open: the name typed so far, and what asked for the
/// profile, which decides what happens once it exists (DEV-1410).
public struct ProfileCreation: Equatable, Sendable {
	public enum Purpose: Equatable, Sendable {
		/// The Profiles menu: a profile with a first space of its name, which the window shows.
		case profile

		/// New Profile… in Create a Space's Profile pop-up: the profile alone, which becomes the
		/// pop-up's choice. The page makes the space.
		case spaceCreation

		/// New Profile… where a space's profile is chosen: the profile alone, then the space's
		/// move to it, asked about like a move to any other profile.
		case moveSpace(Space.ID)
	}

	public var purpose: Purpose
	public var name: String

	public init(
		purpose: Purpose,
		name: String = ""
	) {
		self.purpose = purpose
		self.name = name
	}
}

/// The window's New Profile sheet. An action group on the window's state
/// (`CombineReducers(filter:)`).
@CasePathable
public enum ProfileCreationAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	@CasePathable
	public enum UI: Sendable {
		/// Opens the sheet with an empty name.
		case present(ProfileCreation.Purpose)

		case nameChanged(String)

		/// Closes the sheet. Nothing is created or moved, and Create a Space's pop-up keeps its choice.
		case cancel

		case create
	}

	@CasePathable
	public enum Event: Sendable {}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}

@Reducer
internal struct MainProfileCreation {
	internal typealias State = MainFeature.State
	internal typealias Action = MainFeature.Action

	@Dependency(\.uuid)
	private var uuid

	internal init() {}

	internal var body: some ReducerOf<Self> {
		CombineReducers(filter: \.profileCreation) {
			Pullback(\.profileCreation.ui.present) { state, purpose in
				// A private window's profile is its own.
				guard !state.isPrivate, !state.isClosing else { return .none }
				if case .moveSpace = purpose, state.transferInProgress { return .none }
				state.profileCreation = .init(purpose: purpose)
				return .none
			}

			Pullback(\.profileCreation.ui.nameChanged) { state, name in
				state.profileCreation?.name = name
				return .none
			}

			Pullback(\.profileCreation.ui.cancel) { state in
				state.profileCreation = nil
				return .none
			}

			Pullback(\.profileCreation.ui.create) { state in
				// The sheet closes with the first Create, so a second Return for it finds none
				// and creates nothing (DEV-774).
				guard let creation = state.profileCreation, !state.isPrivate, !state.isClosing else { return .none }

				let name: String = creation.name.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !name.isEmpty else { return .none }

				state.profileCreation = nil
				switch creation.purpose {
				case .profile:
					return .send(.sidebar(.ui(.createProfile(name))))

				case .spaceCreation:
					guard let id = createProfile(named: name, in: &state) else { return .none }
					state.spaceCreationProfile = id
					return .send(.synchronize)

				case let .moveSpace(spaceID):
					// A move already under way would refuse this one and leave the profile unused.
					guard
						!state.transferInProgress,
						state.sidebar.organization.spaces.ids.contains(spaceID)
					else {
						state.sidebar.message = String.localized(.appUI.management.workspaceChanged)
						return .none
					}
					guard let id = createProfile(named: name, in: &state) else { return .none }

					// The profile is published by itself: it stays when the move is cancelled.
					return .concatenate(
						.send(.synchronize),
						.send(.transfer(.ui(.moveSpaceToProfile(spaceID, id))))
					)
				}
			}
		}

		// The page's draft is done with the profile made for it once its space exists.
		CombineReducers(filter: \.sidebar) {
			Pullback(\.sidebar.ui.createSpace) { state, _ in
				state.spaceCreationProfile = nil
				return .none
			}
		}
	}

	/// A profile with no space yet, as Settings makes one. Its own undo step. The caller
	/// synchronizes, as a sidebar edit does, so the app saves it and the other windows get it.
	private func createProfile(
		named name: String,
		in state: inout State
	) -> Profile.ID? {
		let id = Profile.ID(rawValue: uuid())
		let created: Bool = state.sidebar.edit { $0.profiles.append(.init(id: id, name: name)) }
		return created ? id : nil
	}
}
