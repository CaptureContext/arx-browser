# Closure attribute order

Order what precedes a closure type from the outside in: specifiers, then `@autoclosure`, `@escaping`, `@convention`, `@Sendable`, and the isolation last, right before the parameter list.

Checked by swift-format: `closure-attribute-order` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/closure-attribute-order

Each attribute answers a question about the closure, and the order follows those questions from the call site in to the body: how the argument is handed over, how the caller writes it, how long the callee keeps it, how it's represented, whether it can cross isolation domains, and where it runs. The isolation sits right before the parameter list because it describes the body, like the effects and result after it.

## Avoid
```swift [Sendability before the lifetime]
public func schedule(_ job: @Sendable @escaping () -> Void) {
	...
}
```

```swift [Isolation before sendability]
public func schedule(_ job: @escaping @MainActor @Sendable () -> Void) {
	...
}
```

```swift [The lifetime before the call-site form]
public func log(_ message: @escaping @autoclosure () -> String) {
	...
}
```

```swift [The representation after sendability]
public func observe(_ handler: @escaping @Sendable @convention(block) () -> Void) {
	...
}
```

## Prefer
```swift [Lifetime, sendability, isolation]
public func schedule(_ job: @escaping @Sendable @MainActor () -> Void) {
	...
}
```

```swift [Call-site form before the lifetime]
public func log(_ message: @autoclosure @escaping @Sendable () -> String) {
	...
}
```

```swift [Dynamic isolation, with the value sent]
public func enqueue(_ job: sending @escaping @isolated(any) () async -> Void) {
	...
}
```

```swift [Caller's isolation, which Swift spells as a specifier]
public func withSpan<Value>(
	_ name: String,
	operation: nonisolated(nonsending) () async throws -> Value
) async rethrows -> Value {
	...
}
```

```swift [Representation before sendability]
public func observe(
	_ handler: @escaping @convention(block) @Sendable () -> Void
) {
	...
}
```

```swift [Declaration attributes before the label]
public init(
	@ViewBuilder content: @escaping @MainActor () -> Content
) {
	...
}
```

The full order, every part optional:

1. **Declaration attributes**, before the label: result builders such as `@ViewBuilder`, `@_inheritActorContext`, `@_implicitSelfCapture`.
2. **Ownership specifier**: `sending`, `inout`, `borrowing` or `consuming`. Swift requires specifiers before any attribute.
3. **`nonisolated(nonsending)`**, when that's the isolation. It's a specifier too, so it can't move next to the parameter list.
4. **`@autoclosure`**: the caller writes an expression, not a closure.
5. **`@escaping`**: the callee keeps the closure past the call.
6. **`@convention(…)`**: how the function value is represented.
7. **`@Sendable`**: the value may cross isolation domains.
8. **Isolation**: a global actor such as `@MainActor`, `@isolated(any)`, or `@concurrent`. At most one, and none when `nonisolated(nonsending)` is used.
9. **The function type**: parameters, `async`, `throws(…)`, `->` and the result, wrapped as in [Closure types](closure-types.md).

When attributes and parameters together don't fit, the attributes stay on the parameter's line and the parameter list wraps, as in [Closure types](closure-types.md). A `typealias` holds the type from `@convention` on. Specifiers, `@autoclosure` and `@escaping` describe the parameter, so they stay where it's declared.

Related: [Closure types](closure-types.md), [Function declarations](function-declarations.md), [Modifier order](modifier-order.md).
