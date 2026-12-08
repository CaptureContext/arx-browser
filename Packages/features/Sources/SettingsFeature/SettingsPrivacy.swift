import BrowserEngineClient
import DiagnosticsClient
import _ComposableArchitecture

/// Settings › Privacy (DEV-887): where websites' passkey requests go (DEV-1488), the crash reports
/// kept on this Mac, and Report a Problem….
/// Collecting at launch keeps new crash reports; Arx never sends them anywhere.
@Reducer
public struct SettingsPrivacy {
	@ObservableState
	public struct State: Equatable {
		/// Share crash reports and the reports kept; `nil` until read.
		public var diagnostics: DiagnosticsClient.Status?

		/// Settings › Privacy › Passkeys (DEV-1488).
		@Shared(.passkeySource)
		public var passkeySource: PasskeySource

		public init(diagnostics: DiagnosticsClient.Status? = nil) {
			self.diagnostics = diagnostics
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
			/// At launch: keeps new crash reports on this Mac.
			case startDiagnostics

			/// Settings › Privacy appeared.
			case loadDiagnostics
			case removeCrashReports

			/// Settings › Privacy › Report a Problem….
			case reportProblem

			/// Settings › Privacy › Passkeys › Use passkeys from.
			case passkeySource(PasskeySource)
		}

		@CasePathable
		public enum Event: Sendable {
			case diagnosticsChanged(DiagnosticsClient.Status)
		}

		@CasePathable
		public enum Delegate: Sendable {
			/// Opens Report a Problem, which AppFeature presents.
			case reportProblem
		}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.diagnostics)
	private var diagnostics

	@Dependency(\.passkeySheets)
	private var passkeySheets

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.startDiagnostics) { _ in
			.run { [diagnostics] send in
				await send(.event(.diagnosticsChanged(diagnostics.collect())))
			}
			.cancellable(id: Cancellation.diagnostics, cancelInFlight: true)
		}

		Pullback(\.ui.loadDiagnostics) { _ in
			.run { [diagnostics] send in
				await send(.event(.diagnosticsChanged(diagnostics.status())))
			}
		}

		Pullback(\.event.diagnosticsChanged) { state, status in
			state.diagnostics = status
			return .none
		}

		Pullback(\.ui.removeCrashReports) { state in
			guard state.diagnostics?.hasReports == true
			else { return .none }

			return .run { [diagnostics] send in
				await send(.event(.diagnosticsChanged(diagnostics.removeCrashReports())))
			}
		}

		Pullback(\.ui.reportProblem) { _ in
			.send(.delegate(.reportProblem))
		}

		// Requests that start afterwards follow it; AppFeature hands the saved one over at launch.
		Pullback(\.ui.passkeySource) { state, source in
			state.$passkeySource.withLock { $0 = source }
			MainActor.assumeIsolated { [passkeySheets] in passkeySheets.setSource(source) }
			return .none
		}
	}

	private enum Cancellation: Hashable {
		case diagnostics
	}
}
