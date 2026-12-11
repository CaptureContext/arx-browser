import BrowserCore
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

/// Settings › Developer: developer mode, the developer header, JavaScript from AppleScript
/// (DEV-909), the local tab highlight, developer tools on local development pages (DEV-1515), and
/// the security data the engine keeps updating (DEV-874).
@Reducer
public struct SettingsDeveloper {
	@ObservableState
	public struct State: Equatable {
		/// The security components; `nil` until the section first reads them.
		public var securityComponents: [BrowserSecurityComponent]?

		/// Developer mode and the switches it allows. A shared key: AppFeature saves its edits.
		@Shared
		public var general: GeneralPreferences

		public init(securityComponents: [BrowserSecurityComponent]? = nil) {
			self.securityComponents = securityComponents
			self._general = Shared(.general)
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
			case developerModeEnabled(Bool)
			case developerHeaderEnabled(Bool)

			/// JavaScript from AppleScript (DEV-909).
			case appleScriptJavaScriptEnabled(Bool)
			case localTabHighlightEnabled(Bool)

			/// Developer tools on local development pages (DEV-1515).
			case localDeveloperToolsEnabled(Bool)

			/// The Security data section appeared; reads the versions in use.
			case loadSecurityComponents
		}

		@CasePathable
		public enum Event: Sendable {
			case securityComponentsLoaded([BrowserSecurityComponent])
		}

		@CasePathable
		public enum Delegate: Sendable {}

		@CasePathable
		public enum Observation: Sendable {}
	}

	@Dependency(\.browserEngine)
	private var engine

	public init() {}

	public var body: some ReducerOf<Self> {
		Pullback(\.ui.loadSecurityComponents) { _ in
			.run { [engine] send in
				await send(.event(.securityComponentsLoaded(engine.securityComponents())))
			}
			.cancellable(id: Cancellation.load, cancelInFlight: true)
		}

		Pullback(\.event.securityComponentsLoaded) { state, components in
			state.securityComponents = components
			return .none
		}

		Pullback(\.ui.appleScriptJavaScriptEnabled) { state, isEnabled in
			guard !isEnabled || state.general.developerModeEnabled else { return .none }
			state.$general.withLock { $0.appleScriptJavaScriptEnabled = isEnabled }
			return .none
		}

		Pullback(\.ui.localTabHighlightEnabled) { state, enabled in
			state.$general.withLock { $0.localTabHighlightEnabled = enabled }
			return .none
		}

		Pullback(\.ui.localDeveloperToolsEnabled) { state, enabled in
			state.$general.withLock { $0.localDeveloperToolsEnabled = enabled }
			return .none
		}

		Pullback(\.ui.developerHeaderEnabled) { state, enabled in
			state.$general.withLock { $0.developerHeaderEnabled = enabled }
			return .none
		}

		Pullback(\.ui.developerModeEnabled) { state, enabled in
			state.$general.withLock { $0.developerModeEnabled = enabled }
			return .none
		}
	}

	private enum Cancellation: Hashable {
		case load
	}
}
