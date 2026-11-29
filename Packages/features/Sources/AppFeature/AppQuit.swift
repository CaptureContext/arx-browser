import BrowserCore
import Foundation
import _ComposableArchitecture

/// Quitting and relaunching: the warning, the questions open windows and pages ask, and the
/// answers. An action group on the app's state (`CombineReducers(filter:)`).
@CasePathable
public enum AppQuitAction: Sendable {
	case ui(UI)
	case event(Event)
	case delegate(Delegate)
	case observation(Observation)

	@CasePathable
	public enum UI: Sendable {
		case quit

		/// The user's Quit command: asks first when Settings say so.
		case confirmQuit

		case cancelQuit

		case discardAndQuit
	}

	@CasePathable
	public enum Event: Sendable {
		case quitConfirmed(stopAsking: Bool, acceptedLosses: Int)

		/// Quit, and Don't Ask Again, chosen in the question a quit in progress asks again
		/// about downloads it would lose (DEV-1130): the warning goes off, and the quit goes on.
		case quitWarningTurnedOff

		/// The person accepted losing this many downloads in that question, so a retry of the
		/// same quit, after saving or a tab that changed, doesn't ask about them again.
		case quitLossesAccepted(Int)

		/// Relaunch's question about downloads it would lose was cancelled (DEV-1115).
		case relaunchDeclined

		case quitDecision(Bool, [BrowserCore.Tab.ID] = [])

		case retryQuit
	}

	@CasePathable
	public enum Delegate: Sendable {}

	@CasePathable
	public enum Observation: Sendable {}
}
