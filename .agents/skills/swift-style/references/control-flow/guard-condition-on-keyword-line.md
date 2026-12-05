# Multiline guard conditions

When conditions take several lines, `guard` stands alone and every condition starts on its own line.

Checked by swift-format: `guard-condition-on-keyword-line` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/guard-condition-on-keyword-line

With `guard` alone on its line, the conditions form one indented list. Each one starts one tab in, so they line up at any tab width, and none of them competes with the keyword for attention. The `else` line then closes the list at the same level as `guard`.

## Avoid
~~~swift [First condition on the `guard` line]
guard let self,
	let firstInt,
	firstInt.isMultiple(of: 2)
else { return nil }
~~~

```swift [Conditions aligned under the first with spaces]
guard let self,
      let firstInt,
      firstInt.isMultiple(of: 2)
else { return nil }
```

~~~swift [First condition on the `guard` line, with a block `else`]
guard let session,
	session.isActive
else {
	logger.logError("session is not active")
	service.cleanup()
	return
}
~~~

~~~swift [Two lines of conditions with `else` on the last]
guard let request = pending[id],
	request.isCancellable else { return }
~~~

## Prefer
~~~swift [Several conditions with a simple `else`]
guard
	let self,
	let firstInt,
	firstInt.isMultiple(of: 2)
else { return nil }
~~~

~~~swift [Several conditions with a complex `else`]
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

~~~swift [Two conditions listed under `guard`]
guard
	let request = pending[id],
	request.isCancellable
else { return }
~~~

```swift [A complex condition named first]
let windowsMatch: Bool = request.matches(
	state.main,
	state.windows,
	closing: tabID
)
let peeksAreIdle: Bool = request.peeksAreIdle(state.peeks, closing: tabID)
guard
	windowsMatch,
	peeksAreIdle
else { return }
```

Two short conditions that fit on one line can stay there: `guard isNumber, isFinite` with `else { return nil }` on the same line or the next. Listing them under `guard` is fine too. A condition too complex to read in a list is better extracted to a named value first, as in the last example.
