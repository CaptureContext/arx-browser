# Guard `else` placement

A condition that starts on the `guard` line ends with `else {` when the `else` body is multiline.

Checked by swift-format: `guard-split-else-block` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/guard-split-else-block

`) else {` or `condition else {` keeps the block attached to its guard, so the eye reads one statement from `guard` to the closing brace. There are two clear shapes for a multiline `else`: the condition on the `guard` line with `else {` after it, or `guard` alone with every condition on its own line and `else {` starting the next line.

## Avoid
~~~swift [`else` alone under a one-line condition]
guard let session = sessions[id]
else {
	logger.logError("no session for \(id)")
	return
}
~~~

~~~swift [`else` alone after a multiline call]
guard SiteShortcutState.delivers(
	press,
	focusedPage: focused.map(Self.page)
)
else {
	store.send(.siteShortcuts(
		.ui(.heldKeyDropped(press.key))
	))
	continue
}
~~~

```swift [A single throw in a separate block]
guard let pattern = loadAHAPPattern(named: "ShieldTransient")
else {
	throw Failure.couldNotLoadAHAPPPattern
}
```

## Prefer
~~~swift [`else {` after a one-line condition]
guard let session = sessions[id] else {
	logger.logError("no session for \(id)")
	return
}
~~~

~~~swift [`) else {` after a multiline call]
guard SiteShortcutState.delivers(
	press,
	focusedPage: focused.map(Self.page)
) else {
	store.send(.siteShortcuts(
		.ui(.heldKeyDropped(press.key))
	))
	continue
}
~~~

~~~swift [Conditions on their own lines, then `else {`]
guard
	let session = sessions[id],
	session.isActive
else {
	logger.logError("no active session for \(id)")
	return
}
~~~

```swift [A single throw on two lines]
guard let pattern = loadAHAPPattern(named: "ShieldTransient")
else { throw Failure.couldNotLoadAHAPPPattern }
```

The last case isn't a block at all: one throw, return or call fits the two-line shape from "Medium guards on two lines".
