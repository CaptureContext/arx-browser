# Type layout

A type's members come in a fixed order, enums start with their cases, and classes are `final` unless meant for subclassing.

Checked by swift-format: `type-layout` (warning only)

Web: https://utils.capturecontext.dev/styleguide/type-layout

When every type is laid out the same way, a reader knows where to look: storage near the top, then how the value is made, then what it computes and does. Order a type's contents:

1. Operator implementations, such as `==`
2. Stored properties: plain ones, then wrapped or macro-attributed ones, each from `private` to `open` or by meaning
3. Initializers: convenience, designated, required, helpers such as `_init`, then method overrides in classes
4. Computed properties
5. Methods, `hash(into:)` first
6. Extensions: extracted helpers and nested types, then local extensions of imported types

## Avoid
```swift [Methods before stored properties]
public struct Download {
	public func cancel() { ... }

	public var url: URL
	public var progress: Double
}
```

```swift [An initializer after computed properties]
public struct Download {
	public var url: URL
	public var progress: Double

	public var isFinished: Bool { progress >= 1 }

	public init(
		url: URL,
		progress: Double = 0
	) { ... }
}
```

```swift [An operator implementation at the bottom]
public struct Version: Equatable {
	public var major: Int
	public var minor: Int

	public static func == (lhs: Self, rhs: Self) -> Bool { ... }
}
```

```swift [A nested type before the enum's cases]
public enum Placement {
	public struct Offset { ... }

	case leading
	case trailing(Offset)
}
```

```swift [A class open to subclassing by default]
internal class ImageCache { ... }
```

## Prefer
```swift [Stored, initializers, computed, then methods]
public struct Download {
	public var url: URL
	public var progress: Double

	public init(
		url: URL,
		progress: Double = 0
	) {
		self.url = url
		self.progress = progress
	}

	public var isFinished: Bool { progress >= 1 }

	public func cancel() { ... }
}
```

```swift [An operator implementation first]
public struct Version: Equatable, Hashable {
	public static func == (lhs: Self, rhs: Self) -> Bool { ... }

	public var major: Int
	public var minor: Int

	public init(
		major: Int,
		minor: Int
	) {
		self.major = major
		self.minor = minor
	}

	public func hash(into hasher: inout Hasher) { ... }
}
```

```swift [Cases first, then nested types]
public enum Placement {
	case leading
	case trailing(Offset)

	public struct Offset { ... }
}
```

```swift [Plain stored properties, then wrapped ones]
internal struct TabView: View {
	private let tab: Tab

	@SwiftUI.State
	private var isHovered: Bool = false

	@Environment(\.colorScheme)
	private var colorScheme

	internal init(tab: Tab) {
		self.tab = tab
	}

	internal var body: some View { ... }
}
```

```swift [A final class with its overrides after the initializers]
internal final class TabCell: NSTableCellView {
	private let titleLabel: NSTextField

	internal override init(frame: NSRect) {
		self.titleLabel = .init(labelWithString: "")
		super.init(frame: frame)
	}

	internal required init?(coder: NSCoder) { nil }

	internal override func layout() { ... }

	internal var title: String { titleLabel.stringValue }

	internal func configure(with tab: Tab) { ... }
}
```

```swift [Helpers and local extensions at the end]
internal struct Download { ... }

extension Download {
	internal enum Phase { ... }
}

extension URL {
	internal var isDownloadable: Bool { ... }
}
```

A class not meant for subclassing is `final`, which also tells the reader no subclass changes its behavior. How a struct is initialized has its own rule: [Struct initializers](struct-initializers.md).
