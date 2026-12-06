# Short `if` conditions

Don't spread boolean conditions over several lines. Keep short ones together or extract a named value.

Checked by swift-format: `if-multiline-conditions` (warning only)

Web: https://utils.capturecontext.dev/styleguide/if-multiline-conditions

A named value tells the reader what the conditions mean together, so the `if` reads as a sentence: `if movesToTheSpacesProfile`. Short conditions that fit on one line stay with the keyword, and a simple `if` with a simple body stays on one line.

## Avoid
```swift [Boolean conditions, each on its own line]
if
	after.profileID != before.profileID,
	space.profileID == after.profileID,
	result.profiles[id: before.profileID] != nil
{
	result.spaces[index] = updated
}
```

```swift [Conditions continued under the first]
if state.isReady,
	state.spaces.isEmpty {
	state.spaceMove = nil
}
```

```swift [Two short conditions split apart]
if
	isNumber,
	isFinite
{
	work()
}
```

## Prefer
~~~swift [A simple `if` on one line]
if exitEarly { return }
~~~

```swift [Short conditions together]
if isNumber, isFinite {
	work()
} else {
	otherWork()
}
```

```swift [A named value for long conditions]
let movesToTheSpacesProfile: Bool = after.profileID != before.profileID
&& space.profileID == after.profileID
&& result.profiles[id: before.profileID] != nil

if movesToTheSpacesProfile {
	result.spaces[index] = updated
}
```

```swift [Bindings take the guard's layout]
if
	let spaceID = state.spaceMove,
	state.spaces[id: spaceID] == nil
{
	state.spaceMove = nil
}
```

```swift [A case pattern takes the guard's layout]
if
	case let .open(id) = state.mode,
	id == target
{
	close()
}
```

A list that binds values (`if let`, `if case`) can't become a named value, so it may take the guard's layout: `if` alone, one condition per line, and `{` on its own line.

`if` and `guard` are laid out differently on purpose. A guard's list ends at `else`, a line that starts back at the keyword, so listed conditions never touch the code that follows. An `if` has no such line. Its list runs straight into its body, and the only layout that keeps the two apart puts `{` on a line of its own, which is unusual for Swift. That price is worth paying for bindings and patterns, which have nowhere else to go. Boolean conditions do: one line when they're short, a named value when they aren't.

When the conditions decide whether to leave the function, a `guard` often fits better and saves a level of nesting: see [Keep the golden path left](golden-path.md). A single positive condition is the exception. `if hasError { return }` reads better than `guard !hasError else { return }`, unless it sits in a run of guards, where staying with `guard` keeps the run consistent.
