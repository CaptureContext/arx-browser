# Space around attributed declarations

An attribute stack and its declaration are one unit, with a blank line before and after.

Checked by swift-format: `attributed-declaration-spacing` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/attributed-declaration-spacing

A blank line around each attributed declaration shows which attributes belong to which declaration. The reader sees every unit at a glance, however many attributes it carries.

## Avoid
```swift [Stacked dependencies]
internal struct Feature {
	@Dependency(\.someDependency1)
	private var someDependency1
	@Dependency(\.someDependency2)
	private var someDependency2
}
```

```swift [A plain property right after an attributed one]
internal struct Feature {
	@Dependency(\.uuid)
	private var uuid
	private let value: Int
}
```

```swift [An attributed property right after a plain one]
internal struct ContentView {
	private let title: String
	@SwiftUI.State
	private var isExpanded: Bool = false
}
```

```swift [Attributed methods next to each other]
internal final class Controller {
	@objc
	internal func refresh() {}
	@objc
	internal func reload() {}
}
```

## Prefer
```swift [Each dependency as its own unit]
internal struct Feature {
	@Dependency(\.someDependency1)
	private var someDependency1

	@Dependency(\.someDependency2)
	private var someDependency2

	private let value: Int
}
```

```swift [A plain property group, then an attributed one]
internal struct ContentView {
	private let title: String
	private let subtitle: String

	@SwiftUI.State
	private var isExpanded: Bool = false
}
```

```swift [Several attributes of one declaration kept together]
internal final class Controller {
	@MainActor
	@objc
	internal func refresh() {}

	@objc
	internal func reload() {}
}
```

Attributes of the same declaration stay together, with no blank line between them. Plain declarations may sit next to each other as usual.
