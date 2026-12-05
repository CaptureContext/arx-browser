# `try await` at the start of the statement

Mark a statement's effects once, at its start: `try await makeProfile(from: session.user())`, not `try makeProfile(from: await session.user())`. An autoclosure argument keeps its own markers.

Checked by: review only. No tool rule yet.

Web: https://utils.capturecontext.dev/styleguide/effect-markers

`try` and `await` cover the whole expression to their right, so one pair at the start marks every call in the statement. The reader sees at the first word that the line can throw and suspend, and the call itself reads without markers in the middle of its arguments.

## Avoid
~~~swift [`await` inside an argument]
try store.send(.loginFinished(
	.success(await apiClient.login())
))
~~~

```swift [Markers split across the statement]
let profile = try makeProfile(from: await session.user())
```

```swift [A marker per call]
try await store.send(.loaded(
	try await client.load()
))
```

## Prefer
```swift [One pair at the start]
try await store.send(.loginFinished(
	.success(apiClient.login())
))
```

```swift [In an assignment]
let profile = try await makeProfile(from: session.user())
```

```swift [An autoclosure keeps its own markers]
// It would be ergonomically better to put `try await` before
// the statement, but we have to make an exception so that
// it compiles
#expect(try await client.load().isEmpty)
```

An autoclosure argument, such as the condition of `#expect` or `XCTAssert`, is evaluated inside the callee, so the markers belong inside it. Whether an argument is an autoclosure depends on the declaration, not on the call, so the formatter doesn't check this rule.

Related: [Hug a lone nested call](nested-call-hugging.md), [Results update state in their task](https://utils.capturecontext.dev/styleguide/tca-task-results).
