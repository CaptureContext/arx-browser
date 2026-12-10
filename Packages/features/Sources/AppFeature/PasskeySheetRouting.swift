import BrowserCore
import BrowserEngineClient
import Foundation
import SettingsFeature
import _ComposableArchitecture

extension AppFeature.State {
	/// The sheet for `event`'s request, on the window showing its tab. Nil when no window shows
	/// it, Arx is quitting, or another tab's passkey sheet is up: that request is cancelled.
	internal func passkeySheetPrompt(for event: BrowserPasskeySheetEvent) -> PasskeySheetPrompt.State? {
		guard
			!shouldQuit,
			let sheet = event.sheet,
			passkeySheet == nil || passkeySheet?.tabID == event.tabID,
			let windowID = windowShowing(event.tabID)
		else { return nil }

		let skipped: Bool = skippedPasskeyChooser == .init(tabID: event.tabID, token: sheet.token)
		return .init(windowID: windowID, tabID: event.tabID, sheet: sheet, skippedChooser: skipped)
	}
}

extension BrowserPasskeySheet {
	/// The chooser's only way to sign in, when it's one that just moves on: a phone or tablet's QR
	/// code (with a security key where Chromium takes one there too), or a security key alone.
	/// There's nothing to choose, so Arx picks it and the sheet opens on its step (Max, DEV-1487).
	/// Nil with two or more ways, and for a way that signs in at once (a saved passkey, Apple
	/// Passwords): the person still says which.
	internal var loneMechanism: Int? {
		guard step == .mechanisms, !isBusy, mechanisms.count == 1 else { return nil }
		switch mechanisms[0].kind {
		case .phone, .securityKey: return 0
		case .applePasswords, .thisDevice, .password, .other: return nil
		}
	}
}

/// Websites' passkey requests reach their tab's window as Arx's own sheet (DEV-1442).
///
/// The sheet is a window sheet the app owns, not a web-modal dialog on the page, so switching
/// tabs, covering the window or moving the page no longer closes it under a pending request
/// (DEV-1482); it closes when the engine says the request left its last step with a sheet.
@Reducer
internal struct PasskeySheetRouting {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	@Dependency(\.passkeySheets)
	private var passkeySheets

	@Dependency(\.signInRoutes)
	private var signInRoutes

	internal var body: some ReducerOf<Self> {
		CombineReducers {
			CombineReducers(filter: \.passkeySheets) {
				Pullback(\.passkeySheets.observe) { _ in
					// The saved Autofill and Passkeys choices, app-wide and per profile (DEV-1492);
					// Settings hands over each change.
					let saved = SignInSettings.saved
					MainActor.assumeIsolated { [signInRoutes] in signInRoutes.apply(saved) }
					return .run { [passkeySheets] send in
						for await event in await passkeySheets.events() {
							await send(.passkeySheets(.changed(event)))
						}
					}
					.cancellable(id: Cancellation.observe, cancelInFlight: true)
				}

				Pullback(\.passkeySheets.changed) { state, event in
					guard let sheet = event.sheet else {
						// The request ended, moved on to macOS's prompt, or the page went away.
						if state.passkeySheet?.tabID == event.tabID { state.passkeySheet = nil }
						if state.dismissedPasskeySheet?.tabID == event.tabID { state.dismissedPasskeySheet = nil }
						if state.skippedPasskeyChooser?.tabID == event.tabID { state.skippedPasskeyChooser = nil }
						return .none
					}
					// A chooser with one way that only moves on is answered at once and never
					// drawn (Max, DEV-1487). Should the engine refuse, the chooser shows.
					if
						let index = sheet.loneMechanism,
						state.dismissedPasskeySheet != .init(tabID: event.tabID, token: sheet.token)
					{
						let (tabID, token, revision) = (event.tabID, sheet.token, sheet.revision)
						let chosen: Bool = MainActor.assumeIsolated { [passkeySheets] in
							passkeySheets.act(tabID, token, revision, .chooseMechanism(index))
						}
						if chosen {
							state.skippedPasskeyChooser = .init(tabID: tabID, token: token)
							return .none
						}
					}
					if var current = state.passkeySheet, current.tabID == event.tabID, current.sheet.token == sheet.token {
						// A new step starts with empty fields.
						if current.sheet.stage != sheet.stage {
							current.pin = ""
							current.pinConfirmation = ""
						}
						current.sheet = sheet
						if state.skippedPasskeyChooser == .init(tabID: event.tabID, token: sheet.token) {
							current.skippedChooser = true
						}
						state.passkeySheet = current
						return .none
					}
					// The person cancelled this one; the engine's last changes before it closes
					// don't bring it back.
					if state.dismissedPasskeySheet == .init(tabID: event.tabID, token: sheet.token) { return .none }

					guard let prompt = state.passkeySheetPrompt(for: event) else {
						let (tabID, token) = (event.tabID, sheet.token)
						MainActor.assumeIsolated { [passkeySheets] in _ = passkeySheets.act(tabID, token, 0, .cancel) }
						return .none
					}
					state.passkeySheet = prompt
					return .none
				}
			}

			Pullback(\.passkeySheet.delegate.dismissed) { state in
				if let sheet = state.passkeySheet {
					state.dismissedPasskeySheet = .init(tabID: sheet.tabID, token: sheet.sheet.token)
				}
				state.passkeySheet = nil
				return .none
			}
		}
		.ifLet(\.passkeySheet, action: \.passkeySheet) { PasskeySheetPrompt().cached() }
	}

	private enum Cancellation: Hashable {
		case observe
	}
}

/// A passkey request the person cancelled, until the engine closes it.
public struct DismissedPasskeySheet: Equatable, Sendable {
	public var tabID: BrowserCore.Tab.ID
	public var token: UInt64

	public init(
		tabID: BrowserCore.Tab.ID,
		token: UInt64
	) {
		self.tabID = tabID
		self.token = token
	}
}
