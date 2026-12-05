# Function declarations

One simple parameter stays inline. Two or more parameters each get their own line, one tab in, with the closing parenthesis back at the declaration's indentation.

Checked by swift-format: `function-declarations` (fixed by `format`), `argument-alignment` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/function-declarations

A signature with one parameter per line reads like a list: every label starts at the same tab, and the effects and return type sit on the closing line where they're easy to find. Adding a parameter changes one line.

## Avoid
```swift [Parameters aligned under the first one]
internal func sendRequest(_ request: URLRequest,
                          using session: URLSession) async throws -> (Data, Response) {
	try await session.data(for: request)
}
```

```swift [First parameter on the declaration line, the rest below]
internal func sendRequest(_ request: URLRequest,
	using session: URLSession) async throws -> (Data, Response) {
	try await session.data(for: request)
}
```

```swift [Initializer parameters aligned under the first one]
internal init(profile: Profile,
              space: Space,
              isPinned: Bool) {
	self.profile = profile
	self.space = space
	self.isPinned = isPinned
}
```

```swift [Closure parameter aligned under the first one]
internal func observe(_ keyPath: KeyPath<State, Bool>,
                      onChange: @escaping (Bool) -> Void) -> Cancellable {
	...
}
```

```swift [Two parameters on one line because they fit]
internal init(title: String, count: Int) {
	self.title = title
	self.count = count
}
```

## Prefer
```swift [One simple parameter inline]
internal func select(_ tab: Tab) {
	selection = tab.id
}
```

```swift [Up to three parameters with one-to-three-character names]
internal func sum(_ a: Int, _ b: Int) -> Int { a + b }
```

```swift [Two short parameters, still one per line]
internal init(
	title: String,
	count: Int
) {
	self.title = title
	self.count = count
}
```

```swift [Several parameters, one per line]
internal func sendRequest(
	_ request: URLRequest,
	using session: URLSession
) async throws -> (Data, Response) {
	try await session.data(for: request)
}
```

```swift [An initializer with several parameters]
internal init(
	profile: Profile,
	space: Space,
	isPinned: Bool
) {
	self.profile = profile
	self.space = space
	self.isPinned = isPinned
}
```

```swift [A closure parameter]
internal func observe(
	_ keyPath: KeyPath<State, Bool>,
	onChange: @escaping (Bool) -> Void
) -> Cancellable {
	...
}
```

Two or more parameters each get their line, even if the signature would fit on one. The exception is a signature like `sum` above: at most three parameters, each named with one to three characters (the internal name counts, not the label), and the line still within the preferred length. `(_ a: Int, _ b: Int)` and `(lhs: Self, rhs: Self)` stay inline; `(title: String, count: Int)` doesn't. A generic function puts even a single parameter on its own line. Generic parameters and `where` clauses follow the same shape: see [Generic declarations](generic-declarations.md). So do long closure types: see [Closure types](closure-types.md).
