# Modifier order

Attributes, then access, then `override`, then `static`, `class` or `final`.

Checked by swift-format: `modifier-order` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/modifier-order

With one fixed order, the access level always comes first and the declaration keyword always comes last. A reader scanning a type finds who can see a member and how it behaves in the same spot on every line.

## Avoid
```swift [Override before the access level]
override internal func viewDidMoveToWindow() {
	super.viewDidMoveToWindow()
}
```

```swift [Static before the access level]
internal final class Cache {
	static public let shared: Cache = .init()
}
```

```swift [Final before the access level]
final public class Cache {}
```

```swift [Static before override]
internal final class CompactCell: Cell {
	public static override var reuseIdentifier: String { "compact" }
}
```

```swift [Class before the access level]
internal class Cell {
	class open var reuseIdentifier: String { "cell" }
}
```

## Prefer
```swift [Access, then override]
internal override func viewDidMoveToWindow() {
	super.viewDidMoveToWindow()
}
```

```swift [Access, then static]
internal final class Cache {
	public static let shared: Cache = .init()
}
```

```swift [Access, then final]
public final class Cache {}
```

```swift [Access, override, then static]
internal final class CompactCell: Cell {
	public override static var reuseIdentifier: String { "compact" }
}
```

```swift [Attributes above the full order]
open class Cell {
	@MainActor
	open class var reuseIdentifier: String { "cell" }
}
```

The full order is attributes, access modifier, `override`, `static`, `class` or `final`, then the name and the type: `open override class var value: Int`.
