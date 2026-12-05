# Short guards on one line

A short guard with a trivial `else` usually stays on one line; a block is fine where the surrounding code reads better that way.

Checked by swift-format: `guard-trivial-else-block` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/guard-trivial-else-block

A one-line guard reads as a single check: the condition and its exit sit together, and the next line is already the work. `return`, `return nil`, `return .none`, `break` and `continue` don't need a block of their own, so the one-line form is the default. The block form is correct too, and sometimes the code around the guard makes it the better choice.

## Avoid
```swift [A lone short guard in a block]
guard isEnabled else {
	return
}
```

```swift [A long guard on one line]
guard let pattern = HapticPatternLibrary.loadShieldTransientFeedbackPattern() else { return }
```

```swift [A short condition over a much longer exit]
guard let self
else { throw LocalError.somethingUnexpectedHappened }
```

```swift [Several conditions crowded onto one line]
guard let self, let firstInt = numbers.first, firstInt.isMultiple(of: 2) else { return nil }
```

```swift [Three conditions that share an exit, on one line]
guard isSidebarEnabled, isToolbarVisible, !isContentLoading else { return }
```

```swift [Several calls in the exit]
guard let self else { logger.logError("self is missing"); return }
```

## Prefer
~~~swift [A bare `return`]
guard isEnabled else { return }
~~~

~~~swift [`return nil`]
guard let self else { return nil }
~~~

```swift [A fallback call]
guard let self else { return fallback() }
```

~~~swift [`continue` and `break` in loops]
for value in values {
	guard value.isValid else { continue }
	guard !value.isTerminal else { break }
	process(value)
}
~~~

```swift [Two short conditions]
guard isEnabled, isLoaded else { return }
```

```swift [Two short conditions, listed]
guard
	isEnabled,
	isLoaded
else { return }
```

```swift [Conditions that share an exit, listed under one guard]
guard
	isSidebarEnabled,
	isToolbarVisible,
	!isContentLoading
else { return }
```

```swift [Blocks where neighbours differ in kind, length and exit]
guard offset >= 0 else {
	return .invalid
}
guard let first = items.first(where: \.isVisible) else {
	return .empty
}
guard first.frame.contains(point) else {
	return .miss
}
```

- A trivial exit is one statement: a bare `return`, `break` or `continue`, a `return` of a literal or of one simple call, or a single `throw`. Returning a value, calling something and throwing are all the same weight here. Extra statements or a comment make the exit complex, and it takes a block.
- A trivial exit can also move to a second line. `guard let self else { return fallback() }` is fine on one line and on two; the lengths of the condition and the exit decide.
- Both forms are correct for a trivial exit. The one-line form is generally preferred, and a lone short guard has no reason to take a block.
- Choose by how the code looks and how it's grouped. Conditions that share an exit usually belong in one guard. Two short ones can stay on the `guard` line or be listed under it. With more, listing them one per line under `guard` is generally better than a longer `guard` line. When neighbouring guards have different exits and switch between conditions and pattern matching, or differ a lot in length, blocks can keep them easier to tell apart. Logical grouping with blank lines can change the choice as well.
- This is a call-site decision that depends on what the code does, so tools leave either form as written when the guard fits the line.
- Most of the other Avoid examples aren't short guards at all, and their shapes are on the pages named below. The three-condition one is fixed by the list shown above.

When the line gets long, or the exit is about as long as the condition, give the `else` its own line: see "Medium guards on two lines". Custom logic, several calls or a comment get a block: see "Blocks for complex `else` branches".
