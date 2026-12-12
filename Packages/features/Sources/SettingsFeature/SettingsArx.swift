import AppUI
import BrowserCore
import DefaultBrowserClient
import Foundation
import _ComposableArchitecture

/// Settings › Arx: the identity card (its style, sharing it and the member number, DEV-701) and
/// the Default Browser row, which shows whether Arx opens links from other apps and offers Make
/// Default when it doesn't, checking again whenever the app becomes active. Its Acknowledgments
/// page opens each entry's site through `delegate(.openAcknowledgment)`.
@Reducer
public struct SettingsArx {
	@ObservableState
	public struct State: Equatable {
		/// Whether Arx is the default browser; `nil` until the row first checks.
		public var defaultBrowser: DefaultBrowserClient.Status?

		/// Whether macOS's default-browser confirmation may be showing.
		public var isRequestingDefaultBrowser: Bool

		/// The result of the last Make Default, so a declined prompt can be explained.
		public var defaultBrowserOutcome: DefaultBrowserClient.Outcome?

		/// Whether the share sheet for the identity card is showing.
		public var isSharingIdentityCard: Bool

		/// The identity card's member number (DEV-701).
		public var memberNumber: MemberNumberFeature.State

		/// The identity card's style. A shared key: AppFeature saves its edits.
		@Shared
		public var general: GeneralPreferences

		/// When this Arx was first installed on this Mac: the identity card's Member since
		/// (DEV-1323). AppFeature records it at launch; Settings only reads it.
		@SharedReader
		public var installDate: Date?

		/// The one date the identity card's Member since shows (DEV-1323): the account's day from
		/// Arx's server once this Mac has a member number, else this Mac's install date.
		public var cardMemberSince: Date? {
			InstallDate.shown(member: memberNumber.number, installedAt: installDate)
		}

		public init() {
			self.defaultBrowser = nil
			self.isRequestingDefaultBrowser = false
			self.defaultBrowserOutcome = nil
			self.isSharingIdentityCard = false
			self.memberNumber = .init()
			self._general = Shared(.general)
			self._installDate = SharedReader(.installDate)
		}
	}

	@CasePathable
	public enum Action: Sendable {
		case memberNumber(MemberNumberFeature.Action)
		case ui(UI)
		case event(Event)
		case delegate(Delegate)
		case observation(Observation)

		@CasePathable
		public enum UI: Sendable {
			/// The Default Browser row appeared; reads the current default.
			case checkDefaultBrowser
			case makeDefaultBrowser

			/// Moves the Settings identity card to its next style and remembers it.
			case cycleIdentityCardStyle
			case selectIdentityCardStyle(IdentityCardStyle)

			/// Opens the share sheet with the identity card as an image.
			case shareIdentityCard

			/// The identity card's share sheet closed.
			case identityCardShareFinished

			/// An entry on the Acknowledgments page was chosen: opens its site.
			case openAcknowledgment(URL)
		}

		@CasePathable
		public enum Event: Sendable {
			/// The app became active again; the default may have changed in System Settings.
			case applicationBecameActive
			case defaultBrowserChecked(DefaultBrowserClient.Status)
			case defaultBrowserRequestFinished(DefaultBrowserClient.Outcome)
		}

		@CasePathable
		public enum Delegate: Sendable {
			/// Opens an acknowledged project's site in a new tab of the front window, which
			/// AppFeature does.
			case openAcknowledgment(URL)
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.defaultBrowser)
	private var defaultBrowser

	public init() {}

	public var body: some ReducerOf<Self> {
		Scope(state: \.memberNumber, action: \.memberNumber) {
			MemberNumberFeature().cached()
		}

		Pullback(\.ui.checkDefaultBrowser) { _ in
			check()
		}

		Pullback(\.event.applicationBecameActive) { state in
			guard !state.isRequestingDefaultBrowser else { return .none }

			return check()
		}

		Pullback(\.event.defaultBrowserChecked) { state, status in
			state.defaultBrowser = status
			if status == .isDefault {
				state.defaultBrowserOutcome = nil
			}
			return .none
		}

		Pullback(\.ui.makeDefaultBrowser) { state in
			guard
				case .otherBrowser = state.defaultBrowser,
				!state.isRequestingDefaultBrowser
			else { return .none }

			state.isRequestingDefaultBrowser = true
			state.defaultBrowserOutcome = nil
			return .merge(
				.cancel(id: Cancellation.check),
				.run { [defaultBrowser] send in
					await send(.event(.defaultBrowserRequestFinished(defaultBrowser.makeDefault())))
				}
			)
		}

		Pullback(\.event.defaultBrowserRequestFinished) { state, outcome in
			state.isRequestingDefaultBrowser = false
			state.defaultBrowserOutcome = outcome
			switch outcome {
			case .accepted, .alreadyDefault:
				state.defaultBrowser = .isDefault
				return .none

			case .declined:
				return check()

			case .unavailable:
				state.defaultBrowser = .unavailable
				return .none
			}
		}

		Pullback(\.ui.cycleIdentityCardStyle) { state in
			state.$general.withLock { $0.identityCardStyle = $0.identityCardStyle.next }
			return .none
		}

		Pullback(\.ui.selectIdentityCardStyle) { state, style in
			state.$general.withLock { $0.identityCardStyle = style }
			return .none
		}

		Pullback(\.ui.shareIdentityCard) { state in
			state.isSharingIdentityCard = true
			return .none
		}

		Pullback(\.ui.identityCardShareFinished) { state in
			state.isSharingIdentityCard = false
			return .none
		}

		Pullback(\.ui.openAcknowledgment) { _, url in
			.send(.delegate(.openAcknowledgment(url)))
		}
	}

	private func check() -> Effect<Action> {
		.run { [defaultBrowser] send in
			await send(.event(.defaultBrowserChecked(defaultBrowser.status())))
		}
		.cancellable(id: Cancellation.check, cancelInFlight: true)
	}

	private enum Cancellation: Hashable {
		case check
	}
}
