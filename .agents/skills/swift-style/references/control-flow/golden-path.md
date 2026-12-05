# Keep the golden path left

Exit early, so the happy path stays on the left margin.

Checked by: review only. This rule depends on what the code does.

Web: https://utils.capturecontext.dev/styleguide/golden-path

Early exits put every failure at the top, each next to its reason. What remains is the happy path, at one indentation level, read straight down from start to finish.

## Avoid
~~~swift [Nested `if let` and `if`]
func process(value: Int?) throws -> Result {
	if let value {
		if value > 0 {
			return compute(value)
		} else {
			throw ProcessError.negativeValue
		}
	} else {
		throw ProcessError.nilValue
	}
}
~~~

```swift [A pyramid of bindings]
func open(_ id: Tab.ID) {
	if let tab = tabs[id: id] {
		if let window = windows[id: tab.windowID] {
			if let space = spaces[id: window.spaceID] {
				activate(space)
				focus(tab, in: window)
			}
		}
	}
}
```

~~~swift [The work in the `else` branch]
func save(_ draft: Draft) throws {
	if !draft.isValid {
		throw DraftError.invalid
	} else {
		let record: Record = .init(draft)
		try store.write(record)
	}
}
~~~

```swift [A loop body inside a condition]
for item in items {
	if item.isVisible {
		layout(item)
		render(item)
	}
}
```

## Prefer
```swift [Guards first]
internal func process(value: Int?) throws -> Result {
	guard let value else { throw ProcessError.nilValue }
	guard value > 0 else { throw ProcessError.negativeValue }
	return compute(value)
}
```

```swift [Bindings unwrapped up front]
internal func open(_ id: Tab.ID) {
	guard
		let tab = tabs[id: id],
		let window = windows[id: tab.windowID],
		let space = spaces[id: window.spaceID]
	else { return }

	activate(space)
	focus(tab, in: window)
}
```

```swift [Failure first, then the work]
internal func save(_ draft: Draft) throws {
	guard draft.isValid else { throw DraftError.invalid }

	let record: Record = .init(draft)
	try store.write(record)
}
```

~~~swift [`continue` in a loop]
for item in items {
	guard item.isVisible else { continue }
	layout(item)
	render(item)
}
~~~

A short `throw` is a trivial exit like `return nil`, so these guards stay on one line. A longer condition or a longer error moves the `else` to a second line: see "Medium guards on two lines".

Nest when that reads better, for example two branches of equal weight:

```swift
if isEditing {
	commit()
} else {
	discard()
}
```
