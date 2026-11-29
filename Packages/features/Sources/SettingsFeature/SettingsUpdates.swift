import AppUpdaterClient
import Foundation
import _ComposableArchitecture

/// The Updates section and Check for Updates…: follows Sparkle's state, checks when asked,
/// turns the automatic check and download switches into Sparkle settings, switches between the
/// Stable and Beta channels, and holds What's New after an update (DEV-888).
///
/// The updater only runs in a configured, signed release build. Everywhere else the first
/// status is unavailable, the section says why, and nothing here reaches Sparkle again.
@Reducer
public struct SettingsUpdates {
	@ObservableState
	public struct State: Equatable {
		/// Sparkle's state for the Updates section and Check for Updates…; `nil` until the app starts the updater.
		public var status: AppUpdaterClient.Status?

		/// What's New after an update (DEV-888): set at the first launch of a newer build until
		/// the sheet is closed.
		public var whatsNew: AppUpdaterClient.WhatsNew?

		public init(
			status: AppUpdaterClient.Status? = nil,
			whatsNew: AppUpdaterClient.WhatsNew? = nil
		) {
			self.status = status
			self.whatsNew = whatsNew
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
			/// Starts the updater once at launch and follows its state.
			case startUpdates

			/// Check Now in Settings, or Check for Updates… in the Arx menu.
			case checkForUpdates
			case automaticallyChecksForUpdates(Bool)
			case automaticallyDownloadsUpdates(Bool)

			/// Quit and Install, while a downloaded update waits for Arx to quit.
			case installUpdate

			/// The sidebar's Update button, the Arx menu's install item, or Settings' Install
			/// Update… (DEV-1437): the next step for a waiting update. A downloaded one quits to
			/// install, as Quit and Install does; a found one opens in Sparkle's window, whose
			/// Install downloads it.
			case installWaitingUpdate

			/// Stable or Beta, in Settings › General › Updates (DEV-888).
			case updateChannel(AppUpdaterClient.Channel)

			/// What's New's Continue, or the sheet closing by itself.
			case dismissWhatsNew

			/// What's New's link to the full release notes.
			case openReleaseNotes
		}

		@CasePathable
		public enum Event: Sendable {
			case updatesChanged(AppUpdaterClient.Status)

			/// The first launch after an update; What's New opens.
			case whatsNewReady(AppUpdaterClient.WhatsNew)

			/// The quit `quitToInstallUpdate` started was cancelled; the update waits for the next one.
			case updateQuitCancelled
		}

		@CasePathable
		public enum Delegate: Sendable {
			/// A downloaded update asked to relaunch; AppFeature quits as usual and Sparkle
			/// installs the update once Arx has exited.
			case quitToInstallUpdate

			/// Opens the full release notes in a new tab.
			case openReleaseNotes(URL)
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.appUpdater)
	private var updater

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.startUpdates) { _ in
			.run { [updater] send in
				for await event in await updater.start() {
					switch event {
					case let .status(status):
						await send(.event(.updatesChanged(status)))

					case .quitRequested:
						await send(.delegate(.quitToInstallUpdate))

					case let .whatsNew(whatsNew):
						await send(.event(.whatsNewReady(whatsNew)))
					}
				}
			}
			.cancellable(id: Cancellation.updates, cancelInFlight: true)
		}

		Pullback(\.event.updatesChanged) { state, status in
			state.status = status
			return .none
		}

		Pullback(\.event.whatsNewReady) { state, whatsNew in
			state.whatsNew = whatsNew
			return .none
		}

		Pullback(\.ui.dismissWhatsNew) { state in
			state.whatsNew = nil
			return .none
		}

		Pullback(\.ui.openReleaseNotes) { state in
			guard let whatsNew = state.whatsNew
			else { return .none }

			state.whatsNew = nil
			return .send(.delegate(.openReleaseNotes(whatsNew.fullNotesURL)))
		}

		Pullback(\.ui.updateChannel) { state, channel in

			// Never downgrades: the installed build stays until the channel has a newer one.
			guard
				state.status?.isAvailable == true,
				state.status?.offersBeta == true || channel == .stable,
				state.status?.channel != channel
			else { return .none }

			state.status?.channel = channel
			return .run { [updater] _ in
				await updater.setChannel(channel)
			}
		}

		Pullback(\.event.updateQuitCancelled) { _ in
			.run { [updater] _ in
				await updater.quitCancelled()
			}
		}

		Pullback(\.ui.installUpdate) { state in
			guard state.status?.isReadyToInstall == true
			else { return .none }

			return .send(.delegate(.quitToInstallUpdate))
		}

		Pullback(\.ui.installWaitingUpdate) { state in
			guard let status = state.status, status.hasWaitingUpdate
			else { return .none }

			if status.isReadyToInstall { return .send(.delegate(.quitToInstallUpdate)) }
			guard status.canCheck
			else { return .none }

			return .run { [updater] _ in
				await updater.showUpdate()
			}
		}

		Pullback(\.ui.checkForUpdates) { state in
			guard state.status?.canCheck == true
			else { return .none }

			return .run { [updater] _ in
				await updater.checkForUpdates()
			}
		}

		Pullback(\.ui.automaticallyChecksForUpdates) { state, isEnabled in
			guard
				state.status?.isAvailable == true,
				state.status?.automaticallyChecks != isEnabled
			else { return .none }

			state.status?.automaticallyChecks = isEnabled
			return .run { [updater] _ in
				await updater.setAutomaticallyChecks(isEnabled)
			}
		}

		Pullback(\.ui.automaticallyDownloadsUpdates) { state, isEnabled in

			// Downloads only happen as part of automatic checks.
			guard
				state.status?.isAvailable == true,
				state.status?.automaticallyChecks == true,
				state.status?.automaticallyDownloads != isEnabled
			else { return .none }

			state.status?.automaticallyDownloads = isEnabled
			return .run { [updater] _ in
				await updater.setAutomaticallyDownloads(isEnabled)
			}
		}
	}

	private enum Cancellation: Hashable {
		case updates
	}
}
