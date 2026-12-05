# `case let` bindings

Write `case let .x(value)`, not `case .x(let value)`.

Checked by swift-format: `pattern-let` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/pattern-let

One `let` before the pattern says once that every name in it is a new binding. The pattern itself then reads like the case it matches, with nothing between the names.

## Avoid
~~~swift [`let` inside a single binding]
switch intent {
case .open(let url): return url.absoluteString
case .close: return nil
}
~~~

~~~swift [`let` before every associated value]
switch intent {
case .search(let query, let engine): return engine.url(for: query)
case .close: return nil
}
~~~

~~~swift [`let` inside an `if case`]
if case .open(let url) = intent {
	open(url)
}
~~~

~~~swift [`let` inside a `guard case`]
guard case .search(let query, _) = intent else { return }
~~~

## Prefer
```swift [A single binding]
switch intent {
case let .open(url): return url.absoluteString
case .close: return nil
}
```

```swift [Several associated values]
switch intent {
case let .search(query, engine): return engine.url(for: query)
case .close: return nil
}
```

~~~swift [An `if case`]
if case let .open(url) = intent {
	open(url)
}
~~~

~~~swift [A `guard case`]
guard case let .search(query, _) = intent else { return }
~~~

~~~swift [A `for case` loop]
for case let .open(url) in intents {
	open(url)
}
~~~

Keep the other form only where the compiler requires it, for example when one pattern mixes `let` and `var`.
