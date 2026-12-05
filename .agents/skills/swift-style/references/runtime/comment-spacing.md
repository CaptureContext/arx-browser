# Space before comments

A comment that follows code in its scope has a blank line before it. A section mark has one after it too.

Checked by swift-format: `comment-spacing` (warning only)

Web: https://utils.capturecontext.dev/styleguide/comment-spacing

A blank line above a comment ties it to the code below, which is the code it describes. The reader sees where one thought ends and the next one, with its explanation, begins.

## Avoid
```swift [A documentation comment right after a property]
public var id: UUID
/// The app's name as the prompt shows it.
public var name: String
```

```swift [A line comment right after a statement]
let request: URLRequest = .init(url: url)
// The first retry often races the server's own restart.
retryCount += 1
```

```swift [A documentation comment right after a closing brace]
internal func open() {
	isOpen = true
}
/// Closes the panel and forgets its selection.
internal func close() {
	isOpen = false
}
```

```swift [A section mark right after code]
internal var isOpen: Bool = false
// MARK: - Actions
internal func open() {
	isOpen = true
}
```

```swift [A section mark right before code]
internal var isOpen: Bool = false

// MARK: - Actions
internal func open() {
	isOpen = true
}
```

## Prefer
```swift [A blank line before a documentation comment]
public var id: UUID

/// The app's name as the prompt shows it.
public var name: String
```

```swift [A blank line before a line comment]
let request: URLRequest = .init(url: url)

// The first retry often races the server's own restart.
retryCount += 1
```

```swift [A section mark set off on both sides]
internal var isOpen: Bool = false

// MARK: - Actions

internal func open() {
	isOpen = true
}
```

```swift [A section mark first in a type]
internal final class PanelController {
	// MARK: - State

	internal var isOpen: Bool = false
}
```

```swift [The first line of a scope]
public struct Client {
	/// Loads the stored value.
	public var load: () -> Int
}
```

```swift [Inside an element list]
let values: [Int] = [
	1,
	// Two is reserved for the legacy format.
	3,
]
```

```swift [After a compiler directive]
#if DEBUG
	// Debug builds keep their data apart from the installed app.
	let folder: String = "Arx Dev"
#endif
```

No blank line is needed when the comment is the first line of its scope, continues an expression (inside an argument or element list), or follows an attribute or compiler directive.

A section mark (`// MARK:`) has a blank line after it as well: it opens a section rather than describing the declaration below, so it stands apart from both sides. Only the blank line before it is dropped when it's the first line of a type. The formatter relies on this when it puts members in order: comments right above a declaration move with it, and a mark stays where the section starts.
