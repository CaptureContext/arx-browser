# Underscored and SPI names

Prefix an API with `_` or `__` when it mirrors a wider one or is exposed through an SPI. Use `@_spi(Internals)` by default, `@_spi(Private)` for unstable workarounds, and a purpose name such as `Testing` for one use.

Checked by swift-format: `spi-internals` (warning only)

Web: https://utils.capturecontext.dev/styleguide/spi-internals

The underscore tells the caller they're reaching past the public surface. The SPI name tells them how far, and what they're signing up for:

- `Internals`, the default: internal logic that consumers may find useful when they use it with care. Users of a library are adults; the API stays out of the public surface, but power users can reach it. Every package spells it the same way, so a reader recognizes it at once.
- `Private`: something we're unsure of ourselves, such as a workaround for one corner case, that likely changes soon. It stays reachable for our own other libraries, and nobody else should build on it.
- A purpose name, such as `Testing`: a capability for one specific use, which the name states.

One declaration can be exposed through several SPIs, such as `Internals` and `Testing`, when it serves each audience.

## Avoid
```swift [A custom name that says nothing about the API]
@_spi(Extra)
public func _update(
	_ state: inout State,
	action: Action
) { ... }
```

```swift [An SPI entry point without an underscore]
@_spi(Internals)
public func updateWithoutObservation(
	_ state: inout State,
	action: Action
) { ... }
```

```swift [An internal mirror of a public API, named like a new one]
extension Store {
	public func send(_ action: Action) { ... }

	internal func sendWithoutAnimation(_ action: Action) { ... }
}
```

```swift [A helper one step further in, with a single underscore]
extension Store {
	@_spi(Internals)
	public func _send(_ action: Action) { ... }

	internal func _sendImmediately(_ action: Action) { ... }
}
```

## Prefer
```swift [An SPI entry point]
@_spi(Internals)
public func _update(
	_ state: inout State,
	action: Action
) { ... }
```

```swift [An unstable workaround for our own libraries]
@_spi(Private)
public func _forceLayoutPass() { ... }
```

```swift [A capability for tests]
@_spi(Testing)
public func _resetCache() { ... }
```

```swift [One declaration behind two SPIs]
@_spi(Internals)
@_spi(Testing)
public var _pendingActions: [Action] { ... }
```

```swift [SPI storage next to its public accessor]
public struct Store {
	@_spi(Internals)
	public var _state: State

	public var state: State { _state }
}
```

```swift [An internal mirror of a public API]
extension Store {
	public func send(_ action: Action) { ... }

	internal func _send(_ action: Action) { ... }
}
```

```swift [A helper one step further in]
extension Store {
	@_spi(Internals)
	public func _send(_ action: Action) { ... }

	internal func __send(_ action: Action) { ... }
}
```

A double underscore marks something one step further in, such as the helper a `_`-prefixed API calls.
