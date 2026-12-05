# Type sugar

`Value?`, `[Value]` and `[Key: Value]` instead of their generic spelling.

Checked by swift-format: `use-shorthand-type-names` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/type-sugar

Swift's own types have a short spelling that every Swift reader knows at a glance. It keeps signatures compact and lets custom collections stand out by name.

## Avoid
```swift [Optional spelled out]
internal var selectedTab: Optional<Tab>
```

```swift [Array spelled out]
internal var names: Array<String> = []
```

```swift [Dictionary spelled out]
internal var counts: Dictionary<String, Int> = [:]
```

```swift [Nested generic spellings]
internal var groups: Dictionary<Space.ID, Array<Optional<Tab>>> = [:]
```

```swift [Generic spelling in a signature]
internal func windows(for ids: Array<Window.ID>) -> Optional<NSWindow> { ... }
```

## Prefer
```swift [An optional]
internal var selectedTab: Tab?
```

```swift [An array]
internal var names: [String] = []
```

```swift [A dictionary]
internal var counts: [String: Int] = [:]
```

```swift [Nested sugar]
internal var groups: [Space.ID: [Tab?]] = [:]
```

```swift [Sugar in a signature]
internal func windows(for ids: [Window.ID]) -> NSWindow? { ... }
```

```swift [A cast to an optional]
let little: [(Window.ID, NSWindow?)] = littleWindows.map {
	($0.key, $0.value as NSWindow?)
}
```

Custom collections keep their names: `IdentifiedArrayOf<Tab>`, `OrderedSet<ID>`.

> [!IMPORTANT]
> Extensions are the exception: write `extension Array where Element == Tab`, not `extension [Tab]`. See [Extensions name the generic type](extension-generic-constraints.md).
