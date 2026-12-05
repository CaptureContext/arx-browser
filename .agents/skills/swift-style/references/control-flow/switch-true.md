# `switch true` for ordered conditions

When several unrelated conditions pick one result in order, list them as cases of `switch true`. It reads like a table, in view builders as well as in assignments.

Checked by swift-format: `switch-true` (warning only), `ternary-nesting` (warning only)

Web: https://utils.capturecontext.dev/styleguide/switch-true

An `if`–`else if` chain nests each condition one brace deeper into the syntax, even though they're all the same kind of choice. `switch true` puts every condition at the same level, one per case, and the first one that holds wins, just like the chain. In a SwiftUI `body` the conditions line up as a list of states the view can be in.

## Avoid
```swift [A chain of conditions choosing a view]
public var body: some View {
	if store.isLoading {
		ProgressView()
	} else if store.items.isEmpty {
		ContentUnavailableView("No downloads", systemImage: "arrow.down.circle")
	} else if store.isFiltering, store.filteredItems.isEmpty {
		ContentUnavailableView.search
	} else {
		DownloadsList(store: store)
	}
}
```

```swift [Nested ternaries over unrelated conditions]
let tint: Color = isDestructive ? .red : (isEnabled ? (isSelected ? .accentColor : .primary) : .secondary)
```

```swift [switch true where every case tests one value]
let title: String = switch true {
case state == .loading: "Loading"
case state == .failed: "Failed"
default: "Items"
}
```

## Prefer
```swift [Conditions choosing a view]
public var body: some View {
	switch true {
	case store.isLoading:
		ProgressView()
	case store.items.isEmpty:
		ContentUnavailableView("No downloads", systemImage: "arrow.down.circle")
	case store.isFiltering && store.filteredItems.isEmpty:
		ContentUnavailableView.search
	default:
		DownloadsList(store: store)
	}
}
```

```swift [Conditions choosing a value]
let tint: Color = switch true {
case isDestructive: .red
case !isEnabled: .secondary
case isSelected: .accentColor
default: .primary
}
```

```swift [One subject, switched on directly]
let title: String = switch state {
case .loading: "Loading"
case .failed: "Failed"
case .loaded: "Items"
}
```

- Cases are checked top to bottom, so order them as you'd order the chain: the most specific condition first.
- `default` is required and stands for the final `else`.
- A case can't bind a value. When a branch needs `if let` or `case let`, keep the `if`, or switch on the value that carries the payload.
- When every case compares one value, switch on that value instead: the compiler then checks that every case is handled.
- Two conditions still read best as an `if`–`else` or a ternary.

Related: [Switch for complex assignments](ternary-switch.md), [Nested ternaries](ternary-nesting.md), [Switch case layout](switch-case-layout.md), [Consistent `if` chains](if-chain-separation.md).
