# Consistent `if` chains

Either every `} else` in a chain has a blank line before it, or none does.

Checked by swift-format: `if-chain-separation` (warning only)

Web: https://utils.capturecontext.dev/styleguide/if-chain-separation

One rhythm per chain lets the reader see every branch as a sibling. Keep the whole chain compact while every branch is compact. Once one branch is complex, expand every branch, simple siblings included, so the blank lines mark branches and not a mix of branches and accidents.

## Avoid
```swift [A blank line before the last branch only]
if condition {
	prepare()
	performComplexWork()
} else if otherCondition {
	fallback()

} else {
	reset()
}
```

```swift [An expanded first branch with compact siblings]
if condition {
	complexLogic()

} else if otherCondition {
	simpleSibling()
} else {
	otherWork()
}
```

```swift [Separation that comes and goes]
if isEditing {
	commit()

} else if isSelecting {
	select()
} else if isDragging {
	drop()

} else {
	cancel()
}
```

## Prefer
```swift [A compact chain]
if isNumber, isFinite {
	work()
} else if isNaN {
	recover()
} else {
	otherWork()
}
```

```swift [An expanded chain]
if condition {
	prepare()
	performComplexWork()

} else if otherCondition {
	fallback()

} else {
	reset()
}
```

```swift [A simple sibling in an expanded chain]
if isEditing {
	commit()
	validate()
	notifyObservers()

} else if isSelecting {
	select()

} else {
	cancel()
}
```

