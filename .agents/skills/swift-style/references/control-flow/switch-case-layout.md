# Switch case layout

Simple cases on one line, medium bodies on the next line, and one complex case expands the whole switch.

Checked by swift-format: `switch-case-layout` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/switch-case-layout

Matching the layout to the size of each body keeps a switch as short as it can be while still readable. A one-line mapping reads like a table, a medium body sits under its case, and an expanded switch gives complex cases room without hiding where the next case starts.

## Avoid
```swift [A simple mapping spread over lines]
switch self {
case .normal:
	.normal
case .custom:
	.custom
}
```

```swift [Several statements on the case line]
switch action {
case let .loaded(items): state.items = items; state.isLoading = false
case .reload: state.isLoading = true; store.addTask { try await load() }
}
```

```swift [A complex case in a compact switch]
switch action {
case .open: openWindow()
case .close: closeWindow()
case let .move(window, space):
	let frame: CGRect = layout.frame(for: window, in: space)
	window.setFrame(frame)
	store.send(.moved(window.id))
}
```

## Prefer
```swift [Simple cases on one line]
switch self {
case .normal: .normal
case .custom: .custom
}
```

```swift [Medium bodies on the next line]
switch action {
case let .loaded(items):
	state.items = items
	state.isLoading = false
case .reload:
	state.isLoading = true
}
```

```swift [One complex case expands every case]
switch action {
case .open:
	openWindow()

case .close:
	closeWindow()

case let .move(window, space):
	let frame: CGRect = layout.frame(for: window, in: space)
	window.setFrame(frame)
	store.send(.moved(window.id))
}
```

The first Avoid example is a mapping of values, which reads best as a table. Cases that each run a statement may sit on the case line or under it, with or without blank lines between them, as long as the whole switch does the same.

When the cases are expanded, every case after the first has a blank line before it: see "Consistent switch cases".
