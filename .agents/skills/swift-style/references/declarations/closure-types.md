# Closure types

A short closure type stays on one line. A long one opens its parameter list after the attributes, gives each parameter its own line, and closes it before the effects and the arrow. A tuple result or a long thrown type wraps the same way.

Checked by swift-format: `closure-types` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/closure-types

A closure type is a signature too, and it wraps like one. Each parenthesized list that's too long opens on the line where it starts, takes one element per line a tab in, and closes back at the indentation it opened at. Attributes stay in front of the parameter list. Effects and the arrow follow its closing parenthesis, so the shape reads as attributes, inputs, effects, output.

## Avoid
```swift [A long closure type on one line]
public func withObservation(
	operation: @escaping @Sendable @MainActor (Store<State, Action>, ObservationContext, AnyCancellable?) async -> Void
) {
	...
}
```

```swift [Parameters aligned under the opening parenthesis]
public func withObservation(
	operation: @escaping @Sendable @MainActor (Store<State, Action>,
	                                           ObservationContext) async -> Void
) {
	...
}
```

```swift [The list closed on the last parameter's line]
public func withObservation(
	operation: @escaping @Sendable @MainActor (
		Store<State, Action>,
		ObservationContext) async -> Void
) {
	...
}
```

```swift [Attributes broken away from the parameter list]
public func withObservation(
	operation: @escaping
		@Sendable
		@MainActor
		(Store<State, Action>, ObservationContext) async -> Void
) {
	...
}
```

```swift [The parameter list moved under the attributes]
public func withObservation(
	operation: @escaping @Sendable @MainActor
	(Store<State, Action>, ObservationContext) async -> Void
) {
	...
}
```

```swift [The result moved to a line of its own]
public func withObservation(
	operation: @escaping @Sendable @MainActor (Store<State, Action>, ObservationContext)
	async -> Void
) {
	...
}
```

```swift [A tuple result wrapped without its own list]
public func withTransfer(
	operation: @escaping @Sendable (
		TransferRequest,
		TransferSession
	) async throws -> (TransferReceipt,
		TransferMetrics)
) {
	...
}
```

## Prefer
```swift [A short closure type on one line]
public func observe(
	_ keyPath: KeyPath<State, Bool>,
	onChange: @escaping @Sendable (Bool) -> Void
) -> Cancellable {
	...
}
```

```swift [Parameters on their own lines]
public func withObservation(
	operation: @escaping @Sendable @MainActor (
		Store<State, Action>,
		ObservationContext
	) async -> Void
) {
	...
}
```

```swift [A tuple result wrapped like the parameters]
public func withTransfer(
	operation: @escaping @Sendable (
		TransferRequest,
		TransferSession
	) async throws -> (
		TransferReceipt,
		TransferMetrics
	)
) {
	...
}
```

```swift [A nested tuple and a long thrown type]
public func withTransfer(
	operation: @escaping @Sendable (
		TransferRequest,
		TransferSession,
		(
			source: URL,
			destination: URL
		)
	) async throws(
		TransferSessionInterruptedError
	) -> (
		TransferReceipt,
		TransferMetrics
	)
) {
	...
}
```

```swift [A long type that repeats, named once]
public typealias TransferOperation = @Sendable (
	TransferRequest,
	TransferSession
) async throws -> TransferReceipt

public func withTransfer(
	operation: @escaping TransferOperation
) {
	...
}
```

Wrap a list only when it doesn't fit or when its elements carry weight; a short list stays inline even inside a wrapped type, like `(Bool) -> Void` above. A thrown type long enough to wrap is often a sign the error type wants a shorter name. When the same closure type appears in several signatures, a `typealias` names it once; `@escaping` stays at the use site, since it describes the parameter and not the type.

For the order of the attributes in front of the parameter list, see [Closure attribute order](closure-attribute-order.md).

Related: [Function declarations](function-declarations.md), [Generic declarations](generic-declarations.md), [Attributes on their own line](attribute-own-line.md), [Indent with tabs](../fundamentals/tab-indentation.md).
