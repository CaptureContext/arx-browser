# Inlinable APIs in general-purpose packages

In a general-purpose package, mark public functions `@inlinable` and the internal members they use `@usableFromInline`.

Checked by swift-format: `inlinable-public-api` (warning only)

Web: https://utils.capturecontext.dev/styleguide/inlinable-public-api

Small helpers in shared libraries are called across module boundaries. `@inlinable` lets the compiler specialize and inline them at the call site, so a generic helper costs what handwritten code would. An inlinable body can only reach internal members marked `@usableFromInline`.

## Avoid
```swift [A public helper the compiler can't inline]
extension Optional {
	public func or(_ fallback: Wrapped) -> Wrapped {
		self ?? fallback
	}
}
```

```swift [An inlinable body calling a plain internal method]
extension Optional {
	@inlinable
	public func or(_ fallback: Wrapped) -> Wrapped {
		_unwrap(or: fallback)
	}

	internal func _unwrap(or fallback: Wrapped) -> Wrapped {
		self ?? fallback
	}
}
```

```swift [Internal storage behind an inlinable API]
public struct Box<Value> {
	internal var _value: Value

	@inlinable
	public var value: Value { _value }
}
```

```swift [A public initializer of a library type]
public struct Box<Value> {
	public var value: Value

	public init(_ value: Value) {
		self.value = value
	}
}
```

## Prefer
```swift [An inlinable public helper]
extension Optional {
	@inlinable
	public func or(_ fallback: Wrapped) -> Wrapped {
		self ?? fallback
	}
}
```

```swift [An internal method the inlinable body uses]
extension Optional {
	@inlinable
	public func or(_ fallback: Wrapped) -> Wrapped {
		_unwrap(or: fallback)
	}

	@usableFromInline
	internal func _unwrap(or fallback: Wrapped) -> Wrapped {
		self ?? fallback
	}
}
```

```swift [Internal storage the inlinable API reads]
public struct Box<Value> {
	@usableFromInline
	internal var _value: Value

	@inlinable
	public var value: Value { _value }
}
```

```swift [An inlinable initializer]
public struct Box<Value> {
	public var value: Value

	@inlinable
	public init(_ value: Value) {
		self.value = value
	}
}
```

This is for general-purpose packages. App code and feature modules don't need it.
