# Explicit property types

Give a property its type, unless a property wrapper or macro decides it.

Checked by swift-format: `explicit-property-type` (warning only)

Web: https://utils.capturecontext.dev/styleguide/explicit-property-type

A property's type is part of its contract. Written on the left, it's the first thing a reader sees, and the value can drop the type name: `.init(…)`, `.custom(0)`.

## Avoid
```swift [A type inferred from a literal]
internal final class Navigation {
	private var canGoForward = false
	private var visitCount = 0
}
```

```swift [A type inferred from an initializer call]
extension AppLinkApplication {
	private static let chrome = AppLinkApplication(
		path: "/Applications/Google Chrome.app",
		bundleID: "com.google.Chrome"
	)
}
```

```swift [A type inferred from a force-unwrapped value]
internal enum Pages {
	private static let home = URL(string: "https://example.com")!
}
```

```swift [A type inferred from a static member]
internal struct Toolbar {
	internal let style = ToolbarStyle.compact
}
```

```swift [A wrapper that doesn't fix the type]
internal struct ContentView {
	@SwiftUI.State
	private var value = 0
}
```

## Prefer
```swift [Types on the left]
internal final class Navigation {
	private var canGoForward: Bool = false
	private var visitCount: Int = 0
}
```

```swift [An initializer that drops the type name]
extension AppLinkApplication {
	private static let chrome: AppLinkApplication = .init(
		path: "/Applications/Google Chrome.app",
		bundleID: "com.google.Chrome"
	)
}
```

```swift [A force-unwrapped value]
internal enum Pages {
	private static let home: URL = .init(string: "https://example.com")!
}
```

```swift [A static member]
internal struct Toolbar {
	internal let style: ToolbarStyle = .compact
}
```

```swift [A wrapper with a value]
internal struct ContentView {
	@SwiftUI.State
	private var value: Int = 0
}
```

```swift [A wrapper whose contract fixes the type]
internal struct Feature {
	@Dependency(\.continuousClock)
	private var clock
}
```

Three more cases may leave the type out:

- Local variables whose value is a ternary, another variable or a member of one. The type is already in sight.

  ```swift
  let frame = view.frame
  let candidates = isPrimeRequired ? primeCandidates : allCandidates
  ```

  A local set from a literal keeps its type, since a literal doesn't say which type it becomes.

  ```swift
  let retryCount: Int = 3
  let names: [String] = []
  ```

- Local variables with long but simple initializers. Keep the type by moving the value to the next line when it matters.

  ```swift
  let statuses = try await Product.SubscriptionInfo.status(for: groupID)
  ```

  ```swift
  let statuses: [Product.SubscriptionInfo.Status] =
  	try await Product.SubscriptionInfo.status(for: groupID)
  ```

- With `swift-declarative-configuration`, the type goes on the right, to avoid a Swift bug with `callAsFunction`.

  ```swift
  let redRoundedView = CocoaView() { $0
  	.backgroundColor(.red)
  	.layer.scope { $0
  		.cornerCurve(.continuous)
  		.cornerRadius(12)
  	}
  }
  ```
