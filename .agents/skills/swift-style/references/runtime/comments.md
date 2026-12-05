# Comments explain why

Say why, not what. Use `//` and `///`, never `/* */`, and keep comments current.

Checked by swift-format: `no-block-comments` (fixed by `format`), `use-triple-slash-for-documentation-comments` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/comments

The code already says what it does. A comment earns its place by saying why: the constraint, the bug or the decision the code alone can't show. Line comments keep every line of a comment visibly a comment, and `///` is what Xcode and DocC read.

## Avoid
```swift [A block comment that restates the code]
/* increment the retry count */
retryCount += 1
```

```swift [A block comment over several lines]
/*
 The first retry often races the server's own restart,
 so wait a moment before trying again.
 */
try await Task.sleep(for: .milliseconds(200))
```

```swift [A block documentation comment]
/**
 The app's name as the prompt shows it.
 */
public var name: String
```

```swift [A block comment inside a line]
let timeout: Duration = .seconds(30) /* the server's own limit */
```

## Prefer
```swift [A comment that says why]
// The first retry often races the server's own restart.
retryCount += 1
```

```swift [Several lines of line comments]
// The first retry often races the server's own restart,
// so wait a moment before trying again.
try await Task.sleep(for: .milliseconds(200))
```

```swift [A documentation comment]
/// The app's name as the prompt shows it.
public var name: String
```

```swift [Sections and subsections]
// MARK: - Loading

// MARK: Cache

internal func cachedValue(for key: String) -> Data? {
	cache[key]
}
```

Mark sections of complex files with `// MARK: -` and subsections with `// MARK:`. A comment that's no longer true misleads: update it with the code, or delete it.
