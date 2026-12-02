import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

@CasePathable
public enum PageSignInAction: Sendable {
	/// Starts listening to sign-in prompts. Sent once at launch, never in a headless run.
	case observe
	case changed(BrowserPageSignInEvent)
}

/// A server's or proxy's HTTP sign-in (#8), as a sheet on the page's window: who asks, the
/// realm, the username and password, Cancel and Sign In.
@Reducer
public struct PageSignInPrompt {
	@ObservableState
	public struct State: Equatable, Identifiable {
		public let windowID: UUID
		public let tabID: BrowserCore.Tab.ID
		public var prompt: BrowserPageSignIn
		public var username: String
		public var password: String

		public init(
			windowID: UUID,
			tabID: BrowserCore.Tab.ID,
			prompt: BrowserPageSignIn,
			username: String = "",
			password: String = ""
		) {
			self.windowID = windowID
			self.tabID = tabID
			self.prompt = prompt
			self.username = username
			self.password = password
		}

		public var id: UInt64 { prompt.token }
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(ObservationAction<Observation>)

		@CasePathable
		public enum UI: Sendable {
			case usernameChanged(String)
			case passwordChanged(String)
			case signInButtonTapped
			case cancelButtonTapped
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {
			/// The person answered; the sheet closes.
			case answered
		}

		@CasePathable
		public enum Observation: Equatable, Sendable {}
	}

	@Dependency(\.pageSignIns)
	private var pageSignIns

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.usernameChanged) { state, username in
			state.username = username
			return .none
		}

		Pullback(\.ui.passwordChanged) { state, password in
			state.password = password
			return .none
		}

		Pullback(\.ui.signInButtonTapped) { state in
			let (tabID, token) = (state.tabID, state.prompt.token)
			let credentials = BrowserPageSignInCredentials(username: state.username, password: state.password)

			// The password leaves the state with the answer; a later prompt starts empty.
			state.password = ""
			MainActor.assumeIsolated { [pageSignIns] in _ = pageSignIns.answer(tabID, token, credentials) }
			return .send(.delegate(.answered))
		}

		Pullback(\.ui.cancelButtonTapped) { state in
			let (tabID, token) = (state.tabID, state.prompt.token)
			state.password = ""
			MainActor.assumeIsolated { [pageSignIns] in _ = pageSignIns.answer(tabID, token, nil) }
			return .send(.delegate(.answered))
		}
	}
}

extension AppFeature.State {
	/// The sheet for `prompt` on `tabID`'s window, or nil when no window shows the tab.
	internal func pageSignInPrompt(
		for prompt: BrowserPageSignIn,
		on tabID: BrowserCore.Tab.ID
	) -> PageSignInPrompt.State? {
		guard !shouldQuit, let windowID = windowShowing(tabID) else { return nil }
		return .init(windowID: windowID, tabID: tabID, prompt: prompt)
	}
}

/// Sign-in prompts reach their tab's window as a sheet (#8). One shows at a time; another tab's
/// prompt waits for it, and a prompt no window shows is cancelled, so the page shows the
/// server's own page instead of waiting.
@Reducer
internal struct PageSignInRouting {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.pageSignIns)
	private var pageSignIns

	internal var body: some ReducerOf<Self> {
		CombineReducers {
			CombineReducers(filter: \.pageSignIns) {
				Pullback(\.pageSignIns.observe) { _ in
					.run { [pageSignIns] send in
						for await event in await pageSignIns.events() {
							await send(.pageSignIns(.changed(event)))
						}
					}
					.cancellable(id: Cancellation.observe, cancelInFlight: true)
				}

				Pullback(\.pageSignIns.changed) { state, event in
					guard let prompt = event.prompt else {
						// Answered, withdrawn, or the page moved on.
						state.waitingPageSignIns[event.tabID] = nil
						guard state.pageSignIn?.tabID == event.tabID else { return .none }
						state.pageSignIn = nil
						return promoteWaiting(&state)
					}
					if var shown = state.pageSignIn, shown.tabID == event.tabID {
						// The same prompt again keeps what the person typed; the tab's next one starts empty.
						guard shown.prompt.token != prompt.token else {
							shown.prompt = prompt
							state.pageSignIn = shown
							return .none
						}
						state.pageSignIn = state.pageSignInPrompt(for: prompt, on: event.tabID)
						if state.pageSignIn == nil { cancel(prompt, on: event.tabID) }
						return .none
					}
					if state.pageSignIn != nil {
						state.waitingPageSignIns[event.tabID] = prompt
						return .none
					}
					present(prompt, on: event.tabID, in: &state)
					return .none
				}
			}

			Pullback(\.pageSignIn.delegate.answered) { state in
				state.pageSignIn = nil
				return promoteWaiting(&state)
			}
		}
		.ifLet(\.pageSignIn, action: \.pageSignIn) { PageSignInPrompt().cached() }
	}

	private func present(
		_ prompt: BrowserPageSignIn,
		on tabID: BrowserCore.Tab.ID,
		in state: inout State
	) {
		guard let shown = state.pageSignInPrompt(for: prompt, on: tabID) else {
			cancel(prompt, on: tabID)
			return
		}
		state.pageSignIn = shown
	}

	/// Shows the oldest waiting prompt a window shows; cancels the ones none does.
	private func promoteWaiting(_ state: inout State) -> Effect<Action> {
		while state.pageSignIn == nil, let next = state.waitingPageSignIns.min(by: { $0.value.token < $1.value.token }) {
			state.waitingPageSignIns[next.key] = nil
			present(next.value, on: next.key, in: &state)
		}
		return .none
	}

	private func cancel(
		_ prompt: BrowserPageSignIn,
		on tabID: BrowserCore.Tab.ID
	) {
		let token = prompt.token
		MainActor.assumeIsolated { [pageSignIns] in _ = pageSignIns.answer(tabID, token, nil) }
	}

	private enum Cancellation: Hashable {
		case observe
	}
}
