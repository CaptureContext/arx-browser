# Name the responsibility, not the role

Name a type after the one job it does. Reach for `Manager`, `Handler`, `Helper` or `Coordinator` only when the surrounding name already says what's managed.

Checked by swift-format: `responsibility-names` (warning only)

Web: https://utils.capturecontext.dev/styleguide/responsibility-names

A name that states the job tells the reader what the type does before they open it, and it keeps the type focused on that job as the code grows.

## Avoid
```swift [A manager for a domain]
internal final class PaymentManager { ... }
```

```swift [A helper around one resource]
internal final class ImageHelper { ... }
```

```swift [A handler that routes events]
internal final class NotificationHandler { ... }
```

```swift [A top-level coordinator]
internal final class AppCoordinator { ... }
```

```swift [A helper namespace for unrelated functions]
internal enum StringHelper {
	internal static func trimmed(_ string: String) -> String { ... }
	internal static func isEmail(_ string: String) -> Bool { ... }
}
```

## Prefer
```swift [The job in the name]
internal final class PaymentProcessor { ... }
```

```swift [The resource and what it does with it]
internal final class ImageCache { ... }
```

```swift [Where the events go]
internal final class NotificationRouter { ... }
```

```swift [A role inside a namespace that names the domain]
extension Checkout {
	internal final class Coordinator { ... }
}
```

```swift [Members on the type they work with]
extension String {
	internal var trimmed: String { ... }
	internal var isEmail: Bool { ... }
}
```

```swift [A generic component with no domain of its own]
internal struct Handler<each Value> { ... }
```

`Checkout.Coordinator` reads well because `Checkout` already names the domain. A generic building block such as `Handler<each Value>` has no domain to name, so the role is the clearest name it can have.
