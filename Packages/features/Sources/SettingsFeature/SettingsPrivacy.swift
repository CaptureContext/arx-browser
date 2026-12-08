import DiagnosticsClient
import _ComposableArchitecture

/// Settings › Privacy (DEV-887): the crash reports kept on this Mac, and Report a Problem….
/// Collecting at launch keeps new crash reports; Arx never sends them anywhere.
@Reducer
public struct SettingsPrivacy {
	@ObservableState
	public struct State: Equatable {
		/// Share crash reports and the reports kept; `nil` until read.
		public var diagnostics: DiagnosticsClient.Status?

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
	}

	private enum Cancellation: Hashable {
		case diagnostics
	}
}
