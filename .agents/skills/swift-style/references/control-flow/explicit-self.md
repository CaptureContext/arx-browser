# Using `self`

Follow the project. `self` is required for assignments in initializers and in methods that call `super`.

Checked by swift-format: `explicit-self` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/explicit-self

`self` is a signal, and it works best when it means something. Next to a `super` call, it marks which members belong to this instance. In an initializer, it marks the stored properties being set. Elsewhere in a struct, and in SwiftUI views, leaving it out keeps the names in front. In everything else, follow the convention the surrounding project uses most.

## Avoid
~~~swift [Bare members next to a `super` call]
override func _init() {
	super._init()
	backgroundColor = .systemBackground
	layer.cornerRadius = 8
}
~~~

```swift [Bare stored properties in an initializer]
init(
	title: String,
	count: Int
) {
	label = title
	total = count
}
```

~~~swift [`self` on every member of a struct]
func visibleItems() -> [Item] {
	self.items.filter { self.isVisible($0) }
}
~~~

~~~swift [`self` throughout a SwiftUI view]
var body: some View {
	Text(self.title)
		.foregroundStyle(self.isSelected ? .primary : .secondary)
}
~~~

## Prefer
~~~swift [Members qualified next to a `super` call]
internal override func _init() {
	super._init()
	self.backgroundColor = .systemBackground
	self.layer.cornerRadius = 8
}
~~~

```swift [With swift-declarative-configuration]
internal override func _init() {
	super._init()
	self.configure { $0
		.backgroundColor(.systemBackground)
	}
}
```

```swift [Stored properties set in an initializer]
internal init(
	title: String,
	count: Int
) {
	self.label = title
	self.total = count
}
```

```swift [A struct method]
internal func visibleItems() -> [Item] {
	items.filter { isVisible($0) }
}
```

```swift [A SwiftUI view]
internal var body: some View {
	Text(title)
		.foregroundStyle(isSelected ? .primary : .secondary)
}
```

Closures that capture `self` weakly follow their own pattern: see "Capturing `self`".
