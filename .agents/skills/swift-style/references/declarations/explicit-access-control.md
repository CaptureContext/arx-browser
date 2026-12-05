# Explicit access control

Every declaration in production code says its access level, `internal` included. Protocol requirements, extensions themselves, enum cases and locals take none.

Checked by swift-format: `explicit-access-control` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/explicit-access-control

When every declaration states its level, the module boundary is visible on each line. A reader knows what's public, internal or private without working out the defaults.

## Avoid
```swift [A type without a level]
struct ArxAppIntents: AppIntentsPackage {
	internal static var includedPackages: [any AppIntentsPackage.Type] { [ApplicationIntents.self] }
}
```

```swift [Members relying on the default]
internal struct Profile {
	var name: String

	func rename(to name: String) -> Self { ... }
}
```

```swift [A restricted setter without the getter's level]
internal final class Counter {
	private(set) var count: Int = 0
}
```

```swift [Members of an extension]
extension String {
	var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
```

```swift [A level on the extension instead of its members]
public extension String {
	var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
```

```swift [A nested type and an initializer]
internal struct Tab {
	enum Kind {
		case pinned
		case regular
	}

	init() {}
}
```

## Prefer
```swift [A type and its members]
internal struct ArxAppIntents: AppIntentsPackage {
	internal static var includedPackages: [any AppIntentsPackage.Type] { [ApplicationIntents.self] }
}
```

```swift [Every member's level written out]
internal struct Profile {
	internal var name: String

	internal func rename(to name: String) -> Self { ... }
}
```

```swift [A restricted setter with the getter's level]
internal final class Counter {
	internal private(set) var count: Int = 0
}
```

```swift [Members of an extension]
extension String {
	internal var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
```

```swift [A nested type and an initializer]
internal struct Tab {
	internal enum Kind {
		case pinned
		case regular
	}

	internal init() {}
}
```

```swift [Protocol requirements and the extension itself take none]
public protocol Reloadable {
	var isLoading: Bool { get }

	func reload()
}

extension Profile: Reloadable {
	public var isLoading: Bool { false }

	public func reload() {}
}
```

Protocol requirements, enum cases and local declarations inside a function body take no access level: they follow the type or scope they're in. An `extension` takes none either. Write the level on each member, so it stays visible on the member's own line.

> [!NOTE]
> Tests, scripts, manifests and focused examples in skills may leave access control out. That's an elision, not a convention for production code.
