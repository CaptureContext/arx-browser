import AppUI
import BrowserCore
import SidebarFeature
import _ComposableArchitecture

/// The Create a Space page's draft while the page shows (DEV-1423): the profile chosen for the
/// space, and the theme chosen over that profile's, if any.
public struct SpaceCreationDraft: Equatable, Sendable {
	public var profileID: Profile.ID
	public var appearance: AppearanceOverride?

	public init(
		profileID: Profile.ID,
		appearance: AppearanceOverride? = nil
	) {
		self.profileID = profileID
		self.appearance = appearance
	}
}

/// The Create a Space page past the last space. An action group on the window's state
/// (`CombineReducers(filter:)`).
@CasePathable
public enum SpaceCreationAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	@CasePathable
	public enum UI: Sendable {
		/// New Space, from the footer's +, the Library's menu, the menu bar, its shortcut or the
		/// command bar: opens the page, which makes the space once it has a name. Where the page
		/// isn't offered (its feature flag off, or a private window) a space is made at once.
		case present

		/// The page opened, or its profile or theme changed.
		case draftChanged(profileID: Profile.ID, appearance: AppearanceOverride?)

		/// The page was taken down: after Cancel, a swipe back, or a space chosen elsewhere.
		case dismissed
	}

	@CasePathable
	public enum Event: Sendable {}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}

@Reducer
internal struct MainSpaceCreation {
	internal typealias State = MainFeature.State
	internal typealias Action = MainFeature.Action

	internal init() {}

	internal var body: some ReducerOf<Self> {
		CombineReducers(filter: \.spaceCreation) {
			Pullback(\.spaceCreation.ui.present) { state in
				guard !state.isClosing else { return .none }
				guard state.offersSpaceCreationPage, !state.isPrivate else {
					return .send(.sidebar(.ui(.newSpace)))
				}

				// The page is in the sidebar. The Library closes as the sidebar lands on the page,
				// as it does for a swipe there.
				state.sidebar.sidebarIsVisible = true
				state.spaceCreationRequests &+= 1
				return .none
			}

			Pullback(\.spaceCreation.ui.draftChanged) { state, value in
				let (profileID, appearance) = value
				guard !state.isPrivate, !state.isClosing else { return .none }
				state.spaceCreationDraft = .init(profileID: profileID, appearance: appearance)
				return .none
			}

			Pullback(\.spaceCreation.ui.dismissed) { state in
				state.spaceCreationDraft = nil
				return .none
			}
		}

		// The space has the draft's theme now, so the chrome keeps its look.
		CombineReducers(filter: \.sidebar) {
			Pullback(\.sidebar.ui.createSpace) { state, _ in
				state.spaceCreationDraft = nil
				return .none
			}
		}
	}
}

extension MainFeature.State {
	/// What the window's chrome shows over the app-wide appearance: the selected space's, or,
	/// while the Create a Space page shows with a theme chosen, that theme over the draft's profile.
	///
	/// - Parameters:
	///   - preview: A drag in a space's own theme panel, standing in for that space's choices.
	///   - draftPreview: A drag in the Create a Space page's theme panel, standing in for the
	///     draft's theme.
	internal func chromeAppearance(
		preview: SpaceAppearancePreview? = nil,
		draftPreview: AppearanceOverride? = nil
	) -> AppearanceOverride {
		if let draft = spaceCreationDraft, let theme = draftPreview ?? draft.appearance {
			return theme.over(sidebar.organization.profiles[id: draft.profileID]?.appearance)
		}
		return sidebar.organization.appearance(ofSpace: sidebar.spaceID, preview: preview)
	}
}
