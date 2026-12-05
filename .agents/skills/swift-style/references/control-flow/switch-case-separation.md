# Consistent switch cases

Either every case after the first has a blank line before it, or none does.

Checked by swift-format: `switch-case-separation` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/switch-case-separation

One rhythm per switch lets the reader scan cases as equals. A compact switch has no blank lines between cases. Once one case is complex enough to need room, every case after the first gets a blank line before it, simple siblings included.

## Avoid
```swift [A blank line before some cases]
switch action {
case .someWork1:
	someWork1()

case .someWork2:
	someWork2()
case .someWork3:
	someWork3()
}
```

```swift [Only the complex case set apart]
switch outcome {
case .busy: return .busy
case .timedOut: return .timedOut

case let .failed(error):
	logger.logError("request failed: \(error)")
	store.send(.retry)
	return .failed
}
```

```swift [A commented case that loses its blank line]
switch action {
case .someWork1:
	someWork1()

// The comment belongs to the case below it.
case .someWork2:
	someWork2()
// So this case needs a blank line above its comment.
case .someWork3:
	someWork3()
}
```

## Prefer
```swift [A compact switch]
switch outcome {
case .other: return .event(.init(state: "closed"))
case .busy: return .busy
case .timedOut: return .timedOut
}
```

```swift [An expanded switch]
switch outcome {
case .busy:
	return .busy

case .timedOut:
	return .timedOut

case let .failed(error):
	logger.logError("request failed: \(error)")
	store.send(.retry)
	return .failed
}
```

```swift [A comment above a case]
switch action {
case .someWork1:
	someWork1()

case .someWork2:
	someWork2()

// Retried work keeps the original request's identifier.
case .someWork3:
	someWork3()
}
```

Once the bodies sit on their own lines, blank lines between the cases are allowed even when every body is a single line, as in the last example. They aren't required there; what matters is that the whole switch does the same thing.

A comment above a case belongs to that case, so the blank line goes above the comment. The blank line before the first case is never needed. "Switch case layout" shows when a case body goes on the case line and when it gets lines of its own.
