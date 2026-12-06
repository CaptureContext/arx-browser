# Medium guards on two lines

When a guard is too long for one line, or its two halves read better apart, the condition takes the first line and `else { … }` the second.

Checked by swift-format: `guard-two-line` (fixed by `format`), `guard-split-else-block` (fixed by `format`), `guard-complex-else-block` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/guard-two-line

Two lines split a guard into its two halves: what must hold, then what happens if it doesn't. Each half stays short enough to take in at a glance, and the `else` line lines up with `guard`, so the exit is easy to find. This works best when `else` makes one call, return or throw.

## Avoid
```swift [A long condition with the exit squeezed on]
guard let pattern = HapticPatternLibrary.loadShieldTransientFeedbackPattern() else { return }
```

```swift [A long condition with a throw squeezed on]
guard let first = candidates.first(where: condition) else { throw LocalError.noMatchingCandidatesFound }
```

```swift [A single throw given a whole block]
guard let pattern = loadAHAPPattern(named: "ShieldTransient")
else {
	throw Failure.couldNotLoadAHAPPPattern
}
```

```swift [A short condition under a much longer exit]
guard let self
else { throw LocalError.somethingUnexpectedHappened }
```

```swift [Two short conditions under a much longer exit]
guard isEnabled, isLoaded
else { throw SomeFailure.componentIsExpectedToBeDisabled }
```

```swift [Discouraged: two short conditions listed, with a block for one long exit]
guard
	isEnabled,
	isLoaded
else {
	throw SomeFailure.componentIsExpectedToBeDisabled
}
```

## Prefer
```swift [A return under a long condition]
guard let pattern = HapticPatternLibrary.loadShieldTransientFeedbackPattern()
else { return }
```

```swift [A throw]
guard let first = candidates.first(where: condition)
else { throw LocalError.noMatchingCandidatesFound }
```

```swift [Returning a call]
guard input.someConditionThatMustBeSatisfied()
else { return cleanup() }
```

```swift [Two short conditions with a short exit]
guard isEnabled, isLoaded
else { return }
```

```swift [Two short conditions with an exit of about the same length]
guard isEnabled, isLoaded
else { throw Failure.notDisabled }
```

```swift [Two short conditions with a long exit]
guard isEnabled, isLoaded else {
	throw SomeFailure.componentIsExpectedToBeDisabled
}
```

```swift [A short condition with a long exit]
guard let self else {
	throw LocalError.somethingUnexpectedHappened
}
```

The last two cases balance the other way: when the exit is much longer than the condition, a block gives it room and keeps the condition on the `guard` line.

Two short conditions with a short exit have three good shapes: one line (`guard isEnabled, isLoaded else { return }`), the two lines above, or a list under `guard` that closes with `else { return }`. With one long exit, keep the conditions on the `guard` line and give the exit a block. Listing two short conditions and also opening a block for a single long statement isn't wrong, but it's discouraged: the exit outweighs the conditions and the guard looks lopsided.

`guard let self` followed by `else { return }` on the next line is also fine, if a little roomy. Weigh the two halves and pick the shape that reads evenly. Tooling can only approximate that: the formatter moves `else` down once a one-line guard passes the preferred line length (80 columns by default), and treats an exit more than 16 characters longer than its condition as the long one. Those numbers are how the tool is built, not part of the rule.
