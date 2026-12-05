# Indent with tabs

Indent Swift with tabs, one per scope, as `.editorconfig` says.

Checked by swift-format: `tab-indentation` (fixed by `format`), `trailing-whitespace` (fixed by `format`), `final-newline` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/tab-indentation

A tab is one level of indentation, and every reader chooses how wide it looks. Someone who likes condensed code sets tabs to 2 columns; someone who wants more room sets 4. The file stays the same for both, so nobody reformats code to read it comfortably.

## Avoid
```swift [Spaces for each level]
internal func process(_ values: [Int]) -> [Int] {
    values.map { value in
        value * 2
    }
}
```

```swift [Conditions aligned with spaces]
if let source = CGImageSourceCreateWithData(data as CFData, nil),
   let identifier = CGImageSourceGetType(source) as String? {
	return identifier
}
```

```swift [Arguments aligned under the first one]
let manager: SessionManager = .init(configuration: configuration,
                                    delegate: delegate)
```

```swift [Whitespace left at the end of a line]
internal func reset() {
	cache.removeAll()   
}
```

## Prefer
```swift [One tab per scope]
internal func process(_ values: [Int]) -> [Int] {
	values.map { value in
		value * 2
	}
}
```

```swift [Each condition on its own line, one tab in]
if
	let source = CGImageSourceCreateWithData(data as CFData, nil),
	let identifier = CGImageSourceGetType(source) as String?
{
	return identifier
}
```

```swift [Arguments on their own lines, one tab in]
let manager: SessionManager = .init(
	configuration: configuration,
	delegate: delegate
)
```

A project without an `.editorconfig` gets this one. A fork or subproject keeps its own.

```ini [.editorconfig]
root = true

[*]
indent_style = tab
tab_width = 2
trim_trailing_whitespace = true
insert_final_newline = true

[*.yml]
indent_style = space
indent_size = 2
```

> [!NOTE]
> `tab_width` is only the default for tools that don't let a reader choose. YAML is indented with spaces and Makefiles with tabs. Every file ends with a newline.
