# Read-only computed properties

Omit `get`, and keep a simple one on one line.

Checked by swift-format: `use-single-line-property-getter` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/read-only-properties

Without `get`, a read-only property's body is just its value. A simple one fits on its declaration line and reads like a stored property with a formula.

## Avoid
```swift [A get block around one expression]
internal var diameter: Double {
	get {
		radius * 2
	}
}
```

```swift [A get block on one line]
internal var isEmpty: Bool { get { items.isEmpty } }
```

```swift [A get block around several statements]
internal var summary: String {
	get {
		let count: Int = items.count
		return "\(count) items"
	}
}
```

```swift [A get block in a subscript]
internal subscript(index: Int) -> Tab {
	get {
		tabs[index]
	}
}
```

## Prefer
```swift [A simple property on one line]
internal var diameter: Double { radius * 2 }
```

```swift [A property that needs a few statements]
internal var summary: String {
	let count: Int = items.count
	return "\(count) items"
}
```

```swift [An expression that carries weight, expanded]
internal var isReadyToSubmit: Bool {
	isValid
	&& !isSubmitting
	&& attachments.allSatisfy(\.isUploaded)
}
```

```swift [A subscript without get]
internal subscript(index: Int) -> Tab { tabs[index] }
```

Expand a property when the declaration is already long, the expression carries weight, or neighboring declarations are multiline. Protocol requirements keep `{ get }`, because there it states what a conforming type must provide.

```swift
internal protocol Shape {
	var area: Double { get }
}
```
