# Extensions name the generic type

Extend `Array`, `Optional` or `Dictionary` with a `where` clause, not `extension [Int]`, `extension Int?` or `extension Array<Int>`. This is the one place where type sugar doesn't apply.

Checked by swift-format: `extension-generic-constraints` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/extension-generic-constraints

An extension adds to a type, and the type here is `Array`, not `[Int]`. Naming it with a `where` clause shows that the extension is constrained and on what, and the same spelling works for a concrete element, a protocol, and several constraints at once. Sugar makes the extension look like it's on a separate type of its own.

This overrides [Type sugar](type-sugar.md) for extension declarations. Everywhere else, keep the sugar.

## Avoid
```swift [Array sugar as the extended type]
extension [Tab] {
	internal var pinned: [Tab] { filter(\.isPinned) }
}
```

```swift [Optional sugar as the extended type]
extension String? {
	internal var orEmpty: String { self ?? "" }
}
```

```swift [Dictionary sugar as the extended type]
extension [Space.ID: [Tab]] {
	internal var tabCount: Int { values.reduce(0) { $0 + $1.count } }
}
```

```swift [Generic arguments on the extended type]
extension Array<Tab> {
	internal var pinned: [Tab] { filter(\.isPinned) }
}
```

## Prefer
```swift [An array of a concrete element]
extension Array where Element == Tab {
	internal var pinned: [Tab] { filter(\.isPinned) }
}
```

```swift [An optional of a concrete type]
extension Optional where Wrapped == String {
	internal var orEmpty: String { self ?? "" }
}
```

```swift [A dictionary with constraints on both sides]
extension Dictionary where Key == Space.ID, Value == [Tab] {
	internal var tabCount: Int { values.reduce(0) { $0 + $1.count } }
}
```

```swift [An array constrained by a protocol]
extension Array where Element: Identifiable {
	internal func element(id: Element.ID) -> Element? {
		first { $0.id == id }
	}
}
```

Inside the extension, signatures still use sugar: `[Tab]`, `Element?`, `[Key: Value]`.

Related: [Type sugar](type-sugar.md).
