# Report errors you don't handle

Use `withErrorReporting` instead of `try?` or printing in `catch`.

Checked by swift-format: `error-reporting` (warning only)

Web: https://utils.capturecontext.dev/styleguide/error-reporting

When an error doesn't get full handling yet, hand it to IssueReporting. Depending on context, it logs the error or raises a runtime warning, so the failure shows up while you work instead of disappearing.

## Avoid
~~~swift [`try?` drops the error]
try? produceError()
~~~

~~~swift [Printing in `catch`]
do {
	try produceError()
} catch {
	print(error)
}
~~~

~~~swift [An empty `catch`]
do {
	try store.save(record)
} catch {}
~~~

~~~swift [`try?` in a task]
Task {
	try? await sync.refresh()
}
~~~

## Prefer
```swift [Synchronous work]
withErrorReporting {
	try produceError()
}
```

```swift [Asynchronous work]
Task {
	await withErrorReporting {
		try await sync.refresh()
	}
}
```

```swift [A value that may fail]
let data: Data? = withErrorReporting {
	try Data(contentsOf: url)
}
```

~~~swift [Reporting from a `catch` that handles part of it]
do {
	try store.save(record)
} catch {
	pendingRecords.append(record)
	reportIssue(error)
}
~~~

