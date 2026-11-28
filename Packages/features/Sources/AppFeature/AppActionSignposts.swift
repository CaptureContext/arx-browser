import BrowserCore
import _ComposableArchitecture

extension Reducer where State == AppFeature.State, Action == AppFeature.Action {
	/// Reduces each action of the app's store inside an `InteractionSignposts` `Action` interval,
	/// so a key's or a click's actions can be counted and timed (`make benchmark`'s native step).
	internal func signpostingActions() -> some Reducer<State, Action> {
		Reduce { state, action in
			InteractionSignposts.reducing(action) {
				self._reduce(into: &state, action: action)
			}
		}
	}
}
