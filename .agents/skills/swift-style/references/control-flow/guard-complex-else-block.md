# Blocks for complex `else` branches

Custom logic, several calls or a comment in `else` get an indented block.

Checked by swift-format: `guard-complex-else-block` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/guard-complex-else-block

An indented block shows at a glance that the exit does real work. Each step gets its own line, so a reader can follow the cleanup in order, and a comment has room to say why the guard can fail.

## Avoid
```swift [Several calls on one line]
guard let self else { logger.logError("self is missing"); service.cleanup(); return }
```

~~~swift [Several calls on the `else` line]
guard let session = sessions[id]
else { logger.logError("no session for \(id)"); return }
~~~

~~~swift [Expanded conditions with a crowded `else`]
guard
	let self,
	let firstInt,
	firstInt.isMultiple(of: 2)
else { logger.logError("something went wrong"); service.cleanup(); throw LocalError.unexpectedFailure }
~~~

```swift [A comment squeezed beside the exit]
guard let self else { return nil } // The view closed while loading.
```

## Prefer
```swift [Several calls]
guard let self else {
	logger.logError("self is missing")
	service.cleanup()
	return
}
```

```swift [Logging before the exit]
guard let session = sessions[id] else {
	logger.logError("no session for \(id)")
	return
}
```

~~~swift [Expanded conditions with an expanded `else`]
guard
	let self,
	let firstInt,
	firstInt.isMultiple(of: 2)
else {
	logger.logError("something went wrong")
	service.cleanup()
	throw LocalError.unexpectedFailure
}
~~~

```swift [A comment that explains the exit]
guard let self else {
	// The view closed while the request was in flight.
	return nil
}
```

A block that holds only `return`, `break`, `continue`, a `return` of a literal or of one simple call, or a single short `throw` is trivial: it usually goes back on one line, though a block is fine where the surrounding code reads better that way. See "Short guards on one line".
