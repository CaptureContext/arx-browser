# Parameter lists in documentation

Use a `- Parameters:` list, even for one parameter.

Checked by swift-format: `documentation-parameters` (warning only)

Web: https://utils.capturecontext.dev/styleguide/documentation-parameters

One list shape for every function means the parameters always sit in the same place, under the same heading. Adding a second parameter later is one new line, not a rewrite.

## Avoid
~~~swift [One `- Parameter` entry]
/// The zoom factor for `profile`.
///
/// - Parameter opener: The ordinary profile that opened `profile`.
~~~

~~~swift [Several `- Parameter` entries]
/// Moves a tab to another window.
///
/// - Parameter tab: The tab to move.
/// - Parameter window: The window that receives it.
~~~

~~~swift [A lowercase `- parameter` entry]
/// Returns whether this folder contains a file at a given path.
/// - parameter path: The relative path of the file to look for.
~~~

## Prefer
```swift [One parameter in a list]
/// The zoom factor for `profile`.
///
/// - Parameters:
///   - opener: The ordinary profile that opened `profile`.
internal func zoomFactor(openedBy opener: Profile) -> Double {
	opener.defaultZoom
}
```

```swift [Several parameters]
/// Moves a tab to another window.
///
/// - Parameters:
///   - tab: The tab to move.
///   - window: The window that receives it.
internal func move(
	_ tab: Tab,
	to window: Window
) {
	window.insert(tab)
}
```

```swift [Parameters with returns and throws]
/// Returns whether this folder contains a file at a given path.
///
/// - Parameters:
///   - path: The relative path of the file to look for.
/// - Returns: `true` when the file exists.
/// - Throws: `FolderError.unreadable` when the folder can't be listed.
internal func containsFile(at path: String) throws -> Bool {
	try contents().contains(path)
}
```

