# Multiline ternaries

`?` and `:` start at the indentation of the line where the expression starts.

Checked by swift-format: `ternary-indentation` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/ternary-indentation

This is how Xcode indents a ternary, so the code keeps its shape when someone re-indents it. The `?` and `:` lines line up with the statement and read as its two outcomes.

## Avoid
```swift [Branches one tab in under an assignment]
self.siteColorOpacity = siteColorOpacity.isFinite
	? min(max(siteColorOpacity, 0), 1)
	: Self.defaultSiteColorOpacity
```

```swift [Branches one tab in under a return]
return isPrimeRequired
	? primeCandidates.first
	: allCandidates.first
```

```swift [Branches aligned with spaces under the condition]
let value = condition
            ? true
            : false
```

```swift [Branches at different indentation]
let title = isEditing
? "Done"
	: "Edit"
```

## Prefer
```swift [Branches at the assignment's indentation]
self.siteColorOpacity = siteColorOpacity.isFinite
? min(max(siteColorOpacity, 0), 1)
: Self.defaultSiteColorOpacity
```

```swift [Branches at the return's indentation]
return isPrimeRequired
? primeCandidates.first
: allCandidates.first
```

```swift [A short ternary on one line]
let value = condition ? true : false
```

```swift [Nested ternaries in parentheses]
return isPrimeRequired
? (isRandom ? primeCandidates.randomElement() : primeCandidates.first)
: (isRandom ? allCandidates.randomElement() : allCandidates.first)
```

A ternary that fits stays on one line. Nesting one ternary in another needs parentheses: see [Nested ternaries](../control-flow/ternary-nesting.md).
