# Pass a function instead of a closure that calls it

When a closure argument only forwards its parameters to a function or initializer, pass that function: `.map(Item.init)`, `Scope(\.toolbar, ToolbarFeature.init)`, `content: SettingsView.init(_:)`.

Checked by swift-format: `function-references` (warning only)

Web: https://utils.capturecontext.dev/styleguide/function-references

A closure that only calls something adds a name for its parameter and a body to read, and says nothing the function's name doesn't. Passed directly, the argument reads as what it is: build each element with `Item.init`, run `ToolbarFeature.init` for the child, show each sheet with `SettingsView.init(_:)`.

## Avoid
```swift [A closure that forwards its parameter]
let items: [Item] = records.map { record in
	Item(record)
}
```

```swift [A trailing closure that only creates the child]
Scope(\.toolbar) {
	ToolbarFeature()
}
```

```swift [A closure that only builds the view]
.sheet(item: $store.scope(\.settings)) { settingsStore in
	SettingsView(settingsStore)
}
```

## Prefer
```swift [The initializer passed in]
let items: [Item] = records.map(Item.init)
```

```swift [A feature's initializer as the child]
Scope(\.toolbar, ToolbarFeature.init)
```

```swift [An overload named by its labels]
.sheet(
	item: $store.scope(\.settings),
	content: SettingsView.init(_:)
)
```

```swift [A closure where the call does more]
.sheet(item: $store.scope(\.settings)) { settingsStore in
	SettingsView(settingsStore)
		.presentationDetents([.medium])
}
```

Keep the closure when it does more than forward: it chains a modifier, reorders or drops arguments, or captures something. When the type has several initializers that fit, name the one you mean with its labels, `SettingsView.init(_:)`, since a bare `.init` is ambiguous.

Related: [Hug a lone nested call](nested-call-hugging.md), [Argument layout](argument-alignment.md).
