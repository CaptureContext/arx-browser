# Switch for complex assignments

Prefer a `switch` expression when a value has more than two choices.

Checked by swift-format: `ternary-nesting` (warning only)

Web: https://utils.capturecontext.dev/styleguide/ternary-switch

A `switch` expression lists every choice as its own case, one per line, so the mapping reads like a table. The compiler checks that every case is handled, and adding a case later is a one-line change.

## Avoid
```swift [A chain of ternaries]
let value = input == .zero
? 0 : input == .one
? 1 : .max
```

```swift [Ternaries nested three deep]
let title: String = state == .loading ? "Loading" : (state == .failed ? "Failed" : (state == .empty ? "No items" : "Items"))
```

~~~swift [A chain of `if` expressions]
let spacing: CGFloat = if size == .small { 4 } else if size == .medium { 8 } else { 12 }
~~~

## Prefer
```swift [A mapping over an enum]
let value: Int = switch input {
case .zero: 0
case .one: 1
case .max: .max
}
```

```swift [A mapping over states]
let title: String = switch state {
case .loading: "Loading"
case .failed: "Failed"
case .empty: "No items"
case .loaded: "Items"
}
```

```swift [Cases that bind values]
let title: String = switch state {
case .loading: "Loading"
case let .failed(error): error.localizedDescription
case let .loaded(items): "\(items.count) items"
}
```

```swift [A choice between two values stays a ternary]
let spacing: CGFloat = isCompact ? 4 : 8
```

A two-level ternary is acceptable when it reads well: see [Nested ternaries](ternary-nesting.md). A `switch` is still the preferred form. When the choices depend on unrelated conditions rather than one value, the same ternary can become a `switch true`: see [`switch true` for ordered conditions](switch-true.md).
