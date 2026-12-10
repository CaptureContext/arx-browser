import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

@CasePathable
public enum PasskeySheetAction: Sendable {
	/// Starts listening to passkey requests and hands the engine the saved passkey source. Sent
	/// once at launch, never in a headless run.
	case observe
	case changed(BrowserPasskeySheetEvent)
}

/// A website's passkey request (DEV-1442) as a sheet on the page's window, in place of Chromium's
/// web-modal dialog: each step Chromium's model reaches, from choosing how to sign in to a
/// security key's PIN. The engine keeps the request; every button here answers the step the
/// person saw, and the engine's next step or its close arrives as a routing event.
@Reducer
public struct PasskeySheetPrompt {
	@ObservableState
	public struct State: Equatable, Identifiable {
		public let windowID: UUID
		public let tabID: BrowserCore.Tab.ID
		public var sheet: BrowserPasskeySheet
		public var pin: String
		public var pinConfirmation: String

		/// Arx chose the request's only way to sign in itself (DEV-1487): there's no chooser to go
		/// back to, so the sheet has no Back and Cancel ends the request.
		public var skippedChooser: Bool

		public init(
			windowID: UUID,
			tabID: BrowserCore.Tab.ID,
			sheet: BrowserPasskeySheet,
			pin: String = "",
			pinConfirmation: String = "",
			skippedChooser: Bool = false
		) {
			self.windowID = windowID
			self.tabID = tabID
			self.sheet = sheet
			self.pin = pin
			self.pinConfirmation = pinConfirmation
			self.skippedChooser = skippedChooser
		}

		public var id: UInt64 { sheet.token }

		/// Setting or changing a PIN asks for it twice.
		public var asksToConfirmPin: Bool {
			guard let pin = sheet.pin else { return false }
			return pin.mode != .entry
		}

		public var canSubmitPin: Bool {
			guard let rule = sheet.pin, !sheet.isBusy else { return false }
			guard pin.count >= rule.minimumLength else { return false }
			return !asksToConfirmPin || pin == pinConfirmation
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(ObservationAction<Observation>)

		@CasePathable
		public enum UI: Sendable {
			case cancelButtonTapped
			case acceptButtonTapped
			case backButtonTapped
			case mechanismTapped(Int)
			case accountTapped(Int)
			case pinChanged(String)
			case pinConfirmationChanged(String)
			case pinSubmitted
		}

		@CasePathable
		public enum Event: Sendable {}

		@CasePathable
		public enum Delegate: Sendable {
			/// The person cancelled, or the request was gone: the sheet closes.
			case dismissed
		}

		@CasePathable
		public enum Observation: Equatable, Sendable {}
	}

	@Dependency(\.passkeySheets)
	private var passkeySheets

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.cancelButtonTapped) { state in
			let (tabID, token, revision) = (state.tabID, state.sheet.token, state.sheet.revision)
			MainActor.assumeIsolated { [passkeySheets] in _ = passkeySheets.act(tabID, token, revision, .cancel) }
			return .send(.delegate(.dismissed))
		}

		Pullback(\.ui.acceptButtonTapped) { state in
			// A PIN step's main button sends the PIN; the engine enables it only once it has one.
			if state.sheet.pin != nil { return .send(.ui(.pinSubmitted)) }
			guard state.sheet.acceptTitle != nil, state.sheet.acceptIsEnabled, !state.sheet.isBusy
			else { return .none }

			return act(.accept, state: state)
		}

		Pullback(\.ui.backButtonTapped) { state in
			guard state.sheet.backTitle != nil, !state.skippedChooser else { return .none }
			return act(.back, state: state)
		}

		Pullback(\.ui.mechanismTapped) { state, index in
			guard state.sheet.step == .mechanisms, state.sheet.mechanisms.indices.contains(index), !state.sheet.isBusy
			else { return .none }

			return act(.chooseMechanism(index), state: state)
		}

		Pullback(\.ui.accountTapped) { state, index in
			guard state.sheet.step == .accounts, state.sheet.accounts.indices.contains(index), !state.sheet.isBusy
			else { return .none }

			return act(.chooseAccount(index), state: state)
		}

		Pullback(\.ui.pinChanged) { state, pin in
			state.pin = pin
			return .none
		}

		Pullback(\.ui.pinConfirmationChanged) { state, pin in
			state.pinConfirmation = pin
			return .none
		}

		Pullback(\.ui.pinSubmitted) { state in
			guard state.canSubmitPin else { return .none }
			let confirmation = state.asksToConfirmPin ? state.pinConfirmation : nil
			let effect = act(.enterPin(state.pin, confirmation: confirmation), state: state)
			// The PIN never stays in the app's state once it's sent.
			state.pin = ""
			state.pinConfirmation = ""
			return effect
		}
	}

	/// Answers the step the person saw. A step that changed meanwhile refuses the answer, and the
	/// sheet stays for the person to look again; the engine's next event redraws it.
	private func act(
		_ action: BrowserPasskeySheetAction,
		state: State
	) -> EffectOf<Self> {
		let (tabID, token, revision) = (state.tabID, state.sheet.token, state.sheet.revision)
		_ = MainActor.assumeIsolated { [passkeySheets] in passkeySheets.act(tabID, token, revision, action) }
		return .none
	}
}
