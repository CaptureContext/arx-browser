import Foundation
import LittleArxFeature
import MainFeature
import _ComposableArchitecture

/// Handles one of a browser window's delegate actions in one place, for the main window and every
/// additional window alike, with the ID of the window it came from. It runs where it sits in the
/// body, in the same pass as the action, as the `Pullback(\.main.delegate.…)` and
/// `Pullback(\.windows)` pair it stands for did.
///
/// A Little Arx window's delegate of the same shape can go to the same handler: pass `little`.
internal struct WindowDelegate<Value>: Reducer {
	internal typealias State = AppFeature.State
	internal typealias Action = AppFeature.Action

	private let extract: (MainFeature.Action.Delegate) -> Value?
	private let extractLittle: ((LittleArxFeature.Action.Delegate) -> Value?)?
	private let handle: (inout State, _ windowID: UUID, Value) -> Effect<Action>

	/// One delegate case of the main window's and additional windows'.
	internal init(
		_ delegate: CaseKeyPath<MainFeature.Action.Delegate, Value>,
		little: CaseKeyPath<LittleArxFeature.Action.Delegate, Value>? = nil,
		_ handle: @escaping (inout State, _ windowID: UUID, Value) -> Effect<Action>
	) {
		self.extract = AnyCasePath(delegate).extract(from:)
		self.extractLittle = little.map { AnyCasePath($0).extract(from:) }
		self.handle = handle
	}

	/// Every delegate action of the main window's and additional windows'.
	internal init(
		_ handle: @escaping (inout State, _ windowID: UUID, Value) -> Effect<Action>
	) where Value == MainFeature.Action.Delegate {
		self.extract = { $0 }
		self.extractLittle = nil
		self.handle = handle
	}

	internal func reduce(into state: inout State, action: Action) -> Effect<Action> {
		switch action {
		case let .main(.delegate(delegate)):
			guard let value = extract(delegate) else { return .none }
			return handle(&state, state.main.id, value)

		case let .windows(.element(id, .delegate(delegate))):
			guard let value = extract(delegate) else { return .none }
			return handle(&state, id, value)

		case let .littleWindows(.element(id, .delegate(delegate))):
			guard let value = extractLittle?(delegate) else { return .none }
			return handle(&state, id, value)

		default:
			return .none
		}
	}
}
