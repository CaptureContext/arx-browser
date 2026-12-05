# Ternaries for simple assignments

A one-line `if` expression assigned to a value is a ternary.

Checked by swift-format: `if-expression-assignment` (warning only)

Web: https://utils.capturecontext.dev/styleguide/if-expression-assignment

A ternary says "one of these two values" in the fewest tokens, so the value being chosen stays in front. The condition, the first value and the second value read left to right with nothing in between.

## Avoid
```swift [Choosing between two strings]
let output: String = if forceUppercase { string.uppercased() } else { string }
```

```swift [Choosing between two numbers]
let spacing: CGFloat = if isCompact { 4 } else { 8 }
```

```swift [Choosing between two styles]
let color: Color = if isSelected { .accentColor } else { .secondary }
```

## Prefer
```swift [Choosing between two strings]
let output: String = forceUppercase ? string.uppercased() : string
```

```swift [Choosing between two numbers]
let spacing: CGFloat = isCompact ? 4 : 8
```

```swift [Choosing between two styles]
let color: Color = isSelected ? .accentColor : .secondary
```

~~~swift [An `if case` expression]
let mode: Mode? = if case let .copy(mode) = item { mode } else { nil }
~~~

`if let` and `if case` expressions are exempt: a ternary can't bind a value. A choice between more than two values is usually a `switch`: see "Switch for complex assignments".
