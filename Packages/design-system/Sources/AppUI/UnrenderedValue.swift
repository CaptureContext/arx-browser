/// A value a view keeps without rendering again when it changes, held in `@State`: for what only
/// its handlers read, or what its body reads when something else renders it. A size measured on
/// every frame of a resize goes here, so the resize renders nothing (29 Nov 2026): the Library's
/// slide resizes the page on every frame with `PageLiveResize` on.
@MainActor
public final class UnrenderedValue<Value> {
	public var value: Value

	public init(_ value: Value) {
		self.value = value
	}
}
