# Generic declarations

A simple constraint stays in the generic list. A short list of generic parameters can stay on one line, a longer one gets a line per parameter, and complex constraints all move to a `where` clause, one per line.

Checked by swift-format: `generic-declarations` (fixed by `format`), `function-declarations` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/generic-declarations

Generic parameters, value parameters and constraints each get their own block, laid out the same way. The reader finds the type parameters, the arguments and the requirements in fixed places, however long the signature grows.

## Avoid
```swift [A generic function on one line]
internal func identifier<Arg>(_ arg: Arg) -> Output {
	// body
}
```

```swift [Several arguments on one line]
internal func zip<Arg1, Arg2>(_ arg1: Arg1, _ arg2: Arg2) -> Output {
	// body
}
```

```swift [Complex constraints inside the generic list]
internal func merge<Arg1: Equatable & Sendable, Arg2: Equatable & Sendable>(
	_ arg1: Arg1,
	_ arg2: Arg2
) -> Output {
	// body
}
```

```swift [Generic parameters of a type on one line]
internal final class MyComplexCustomView<ComplexCustomDelegate, ComplexCustomDataSource, Content> { ... }
```

## Prefer
```swift [One generic parameter, its argument on a new line]
internal func identifier<Arg>(
	_ arg: Arg
) -> Output {
	// body
}
```

```swift [A simple constraint in the generic list]
internal func identifier<Arg: Equatable>(
	_ arg: Arg
) -> Output {
	// body
}
```

```swift [A short generic list on one line]
internal func zip<Arg1, Arg2>(
	_ arg1: Arg1,
	_ arg2: Arg2
) -> Output {
	// body
}
```

```swift [Three one-letter parameters]
internal func pipe<A, B, C>(
	_ f0: @escaping (A) -> B,
	_ f1: @escaping (B) -> C
) -> (A) -> C {
	return { a in f1(f0(a)) }
}
```

```swift [Longer generic parameters, one per line]
internal func connect<
	Upstream,
	Downstream
>(
	_ upstream: Upstream,
	to downstream: Downstream
) -> Output {
	// body
}
```

```swift [Every constraint in the where clause, one per line]
@inlinable
public static func someFunction<
	Arg1,
	Arg2
>(
	_ arg1: Arg1,
	_ arg2: Arg2
) async throws -> Output where
	Arg1: Equatable & Sendable,
	Arg2: Equatable & Sendable
{
	// body
}
```

```swift [A simple constraint joins an existing where clause]
internal static func isPresenting<Wrapped>(
	_ id: Wrapped.ID
) -> Self where
	Wrapped: Identifiable,
	Root == Wrapped?
{
	// body
}
```

```swift [Generic parameters of a type]
internal final class MyComplexCustomView<
	ComplexCustomDelegate,
	ComplexCustomDataSource,
	Content
> { ... }
```

A list of plain names can stay on one line while it's short: up to three names of five letters, four names of four, five names of three, like `<A, B, C>` or `<Arg1, Arg2>`. Longer names, or more of them, go one per line, and a short list may be written one per line as well. Tools measure this as the number of names plus the longest name's length, at most eight; that's how the tool is built, not part of the rule.

When a `where` clause is there anyway, a simple constraint can stay in the generic list next to it, and a short `where` clause can stay on the signature's line:

```swift
internal static func isPresenting<Wrapped: Identifiable>(
	_ id: Wrapped.ID
) -> Self where Root == Wrapped? {
	// body
}
```

Both read fine. Moving the constraint into the `where` clause, one per line, is slightly better, since every requirement is then in one place, and that's the shape the tool writes.

A very simple generic function may stay on one line, like `func id<T>(_ value: T) -> T { value }`. With a multiline `where` clause, the opening brace goes on its own line, so the constraints and the body stay apart.
