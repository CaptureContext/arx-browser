# Attributes on their own line

Every declaration attribute takes a line of its own, so the declaration line starts with its access level.

Checked by swift-format: `attribute-own-line` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/attribute-own-line

With each attribute on its own line, the declaration always starts at the same place, and the attributes read as a list. Adding or removing one changes a single line.

## Avoid
```swift [A property wrapper on the property line]
internal struct Feature {
	@Dependency(\.uuid) private var uuid
}
```

```swift [Two attributes on one line]
@MainActor @objc internal func refresh() {}
```

```swift [An attribute in front of a method]
@objc internal func refresh() {}
```

```swift [An availability attribute in front of a function]
@available(macOS 15, *) internal func pin() {}
```

```swift [An attribute in front of a type]
@MainActor internal final class Model {}
```

## Prefer
```swift [A property wrapper above its property]
internal struct Feature {
	@Dependency(\.uuid)
	private var uuid
}
```

```swift [Each attribute on its own line]
@MainActor
@objc
internal func refresh() {}
```

```swift [An availability attribute with a message]
@available(
	*, deprecated,
	message: """
	Deprecation messages are usually \
	somewhat long and it makes sense \
	to use multiline strings
	"""
)
@objc
internal func refresh() {}
```

```swift [An attribute above a type]
@MainActor
internal final class Model {}
```

```swift [Inlinable public API]
@inlinable
public func clamp(_ value: Double) -> Double {
	min(max(value, 0), 1)
}
```

An availability attribute doesn't follow [Argument layout](../calls-and-operators/argument-alignment.md). `*, deprecated` or the platform list stays together on the first line and the message takes the lines after it, usually as a multiline string. A short one stays on one line: `@available(macOS 15, *)`.

Attributes that aren't on a declaration stay where they are: on imports, parameter types and closures.

```swift
@testable import Arx

internal func run(_ operation: @escaping @MainActor () -> Void) {
	Task { @MainActor in
		operation()
	}
}
```

In general-purpose packages, public functions are `@inlinable` and internal members `@usableFromInline`. See [Inlinable APIs in general-purpose packages](inlinable-public-api.md).
