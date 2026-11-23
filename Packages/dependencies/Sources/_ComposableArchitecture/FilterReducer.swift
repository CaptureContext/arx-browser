import ComposableArchitectureExtensions

extension CombineReducers {
	/// Combines a group's reducers and runs them only for one case of the parent's action, decided
	/// by one check, so every other action skips the whole group.
	///
	/// The reducers inside keep the parent's whole state and action: they read and write any state
	/// and send any action, as they would without the filter, at the position it sits in the body.
	///
	/// A handler that listens to anything outside the group (a child's delegate, another group's
	/// action) can't sit behind the filter: it stays unfiltered at its position, or goes behind its
	/// own case's filter there.
	public init<Group, Base: Reducer<State, Action>>(
		filter group: CaseKeyPath<Action, Group>,
		@ReducerBuilder<State, Action> _ build: () -> Base
	) where Reducers == _FilterReducer<State, Action, Base> {
		let extract = AnyCasePath(group).extract(from:)
		let base: Base = build()
		self.init {
			_FilterReducer(matches: { extract($0) != nil }, base: base)
		}
	}
}

/// What `CombineReducers(filter:)` builds: reducers that run only for the actions a check lets
/// through. Use the initializer, not this type.
public struct _FilterReducer<State, Action, Base: Reducer>: Reducer
where Base.State == State, Base.Action == Action {
	private let matches: (Action) -> Bool
	private let base: Base

	internal init(
		matches: @escaping (Action) -> Bool,
		base: Base
	) {
		self.matches = matches
		self.base = base
	}

	public func reduce(into state: inout State, action: Action) -> Effect<Action> {
		guard matches(action) else { return .none }
		return base._reduce(into: &state, action: action)
	}
}
