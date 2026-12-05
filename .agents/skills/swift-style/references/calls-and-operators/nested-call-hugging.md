# Hug a lone nested call

When a call's only argument is another call, open both on one line and close them together with `))`. Two calls per line at most; each further argument list wraps as usual.

Checked by swift-format: `nested-call-hugging` (fixed by `format`), `argument-layout` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/nested-call-hugging

Wrapping gives each argument list its own level of indentation. When the outer call has nothing but the inner one in it, that level holds a single line and only pushes the real arguments further right. Opening both calls on one line keeps the arguments one tab in, and `))` closes the pair where it opened.

## Avoid
```swift [A level that holds one call]
SomeView(
	Store(
		initialState: SomeFeature.State(),
		reducer: SomeFeature.init
	)
)
```

```swift [Every nested call a level deeper]
await send(
	.event(
		.loginResponse(
			Result {
				try await apiClient.login()
			}
		)
	)
)
```

```swift [Three calls hugged on one line]
try await store.send(.loginFinished(.success(
	apiClient.login()
)))
```

```swift [A hug when the outer call has other arguments]
ExerciseList(store: Store(
	initialState: ExerciseListFeature.State(),
	feature: ExerciseListFeature.init
), style: .monochrome)
```

## Prefer
```swift [Two calls opened together]
SomeView(Store(
	initialState: SomeFeature.State(),
	feature: SomeFeature.init
))
```

```swift [A short tail hugged, the rest wrapped]
try await store.send(.loginFinished(
	.success(apiClient.login())
))
```

```swift [A view that takes only its store]
ExerciseList(Store(
	initialState: ExerciseListFeature.State(),
	feature: ExerciseListFeature.init
))
```

```swift [Other arguments: every call wraps on its own]
ExerciseList(
	store: Store(
		initialState: ExerciseListFeature.State(),
		feature: ExerciseListFeature.init
	),
	style: .monochrome
)
```

A store-driven SwiftUI view that takes nothing but its store takes it unlabeled, so the hug reads `ExerciseList(Store(`. A scoped store, `store.scope(\\.exercises)`, takes one key path and fits on the line, so there's nothing to hug. When the view has other parameters, the store gets its `store:` label and every argument gets its line.

Hug only when the inner call is the outer call's single argument, a trailing closure aside. The pair reads as one step (wrap a store in a view, send an action with its payload), so it costs no clarity. Past two calls on a line, a reader has to count parentheses to find where each one closes.

A trailing closure that only builds a value isn't a reason to hug: pass the initializer as an argument instead, and the call wraps on its own with two arguments. See [Pass a function instead of a closure that calls it](function-references.md) for the `.sheet` case.

Related: [Argument layout](argument-alignment.md), [Pass a function instead of a closure that calls it](function-references.md), [Indent with tabs](../fundamentals/tab-indentation.md), [`try await` at the start of the statement](effect-markers.md).
