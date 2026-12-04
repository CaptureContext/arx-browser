import BrowserCore
import _ComposableArchitecture

/// The window's Library: opening it and its sections, and managing its spaces. An action group on
/// the window's state (`CombineReducers(filter:)`).
@CasePathable
public enum LibraryAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	@CasePathable
	public enum UI: Sendable {
		case libraryOpenChanged(Bool)

		case librarySectionSelected(LibrarySection)

		/// Opens the Library at a section, showing the sidebar if it was hidden: the Media command does this.
		case openLibrary(LibrarySection)

		/// The sidebar's downloads button, which takes the Library button's place while downloads run:
		/// opens the Library on Downloads, or closes it when Downloads already shows.
		case downloadsButtonTapped

		case manageSpaces

		case changeOrganization(OrganizationChange)

		/// Delete Space when another Mac syncs it (DEV-1336): from this Mac only, which the
		/// other Macs keep, or from iCloud, which asks them to remove it too.
		case removeSpace(Space.ID, keepingElsewhere: Bool)

		/// Keep on a space another Mac removed from iCloud (DEV-1336): clears the mark on every Mac
		/// and cancels the removal.
		case keepMarkedSpace(Space.ID)
	}

	@CasePathable
	public enum Event: Sendable {
	}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}
